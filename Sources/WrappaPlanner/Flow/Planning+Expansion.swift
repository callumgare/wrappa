import Foundation
import WrappaExtensionKit
import WrappaSyntax

/// A use being expanded: where planning was before it, and what it's expanding.
struct ExpansionFrame {
  var names: NameTable
  var params: [String: Evaluated]
  var file: Int
  var expansion: Expansion
  var definition: Definition
  /// The use's name, as written, upper case (`TOOLS::INSTALL`).
  var name: String
  var at: SourceLocation
  var tryElses: Int
  var event: HeardEvent?
  /// The name the use's `AS` gives the handle its body returns.
  var asName: String?
  /// What the use may not name through the top level's `FROM` (`Planning.fromOnly(for:)`).
  var fromOnly: (names: [String: DeclID], all: Bool) = ([:], false)
}

// Custom instructions: registered where they're written, and planned where they're used,
// as if their bodies were written there.
// - docs/wrapp/instructions/register.md § "REGISTER INSTRUCTION"
// - docs/wrapp/blocks-and-scope.md § "In a `REGISTER` block"
// - docs/execution-model.md § "What may be computed when" - custom instructions are macros
extension Planning {
  /// A `REGISTER` reached: a custom instruction's block is registered in the stage, with
  /// the names its body reads, a program's as a code instruction; another extension
  /// point's handler is registered as its own; a tool has nothing to plan.
  mutating func planRegister(_ node: BoundStatement, _ keyword: Keyword) async {
    let syntax = node.syntax
    if [
      "REGISTER UNPACKER", "REGISTER PATH-SCHEME", "REGISTER COMMAND-RUNNER", "REGISTER EDITOR",
      "REGISTER MOUNT-TYPE", "REGISTER WATCHABLE",
    ].contains(keyword.name) {
      await planHandlerRegister(node, keyword)
      return
    }
    if keyword.name == "REGISTER INSTRUCTION", syntax.body == nil {
      planCodeRegister(node)
      return
    }
    // docs/extensions/extension-points.md § "REGISTER TOOL" - a tool runs outside any
    // build, so a build has nothing to plan for it; its signature was asked by the pre-pass.
    if keyword.name == "REGISTER TOOL" { return }
    guard keyword.name == "REGISTER INSTRUCTION" else {
      // REGISTER KIND, the one left: a kind, read by --kind=<name> below it.
      planKind(node)
      return
    }
    if declaresInLoop("REGISTER INSTRUCTION", at: syntax.location) { return }
    checkHandleDefaults(node.body ?? [])
    guard let name = syntax.firstPlainWord?.literal else { return }
    let id = declID(syntax.location)
    let key = NameKey.instruction(name)
    if let existing = scope.names[key], existing.id != id {
      // The scope check says so, at the same place.
      problems.append(
        Problem(
          check: "declared-twice",
          message: "the instruction \(name.uppercased()) is registered already here",
          location: syntax.location))
      return
    }
    scope.names[key] = NameEntry(id: id)
    flow.definitions[id] = Definition(
      name: name.uppercased(), node: node, file: scope.file, names: scope.names,
      params: scope.params, topLevel: atTopLevel && expansion.via.isEmpty)
  }

  /// The definition a use names: found where the body it's written in is defined, in its
  /// module's top level as it ends, then where that body is used, as it's planned as if
  /// written there. A name registered by a `REGISTER` that failed has none, and isn't
  /// reported again.
  func definition(named name: String) -> (DeclID, Definition)?? {
    let key = NameKey.instruction(name)
    let module = scope.file == 0 ? [] : [instances[scope.file]?.names ?? [:]]
    for names in [scope.names] + module + expansion.useSites.reversed() {
      guard let id = names[key]?.id else { continue }
      guard let definition = flow.definitions[id] else { return .some(nil) }
      return (id, definition)
    }
    return nil
  }

  /// Starts planning a use's body where its instruction is defined: its `PARAM`s given
  /// by the use's arguments and options, worked out where it's used, or their defaults.
  /// Nil when there's nothing to expand: an instruction not registered here (reported),
  /// or one being expanded already, a cycle the check of its `REGISTER`s reports.
  mutating func beginExpansion(_ node: BoundStatement, name: String) -> ExpansionFrame? {
    guard let found = definition(named: name) else {
      if !Self.throughUnread(name.components(separatedBy: "::").dropLast(), in: scope.names) {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: "\(name) isn't registered here: an instruction is used below its REGISTER, "
              + "in the stage that registers it, one built FROM it, or below the top level's",
            location: node.syntax.location))
      }
      return nil
    }
    guard let (id, definition) = found else { return nil }
    if reportCycle(through: id, useName: name.uppercased(), at: node.syntax.location) {
      return nil
    }
    // docs/wrapp/blocks-and-scope.md § "Lexical scope" - a value from where it's used
    // reaches the body only as a parameter, worked out there; a path in it is resolved
    // there too (docs/wrapp/paths.md § "Paths without a scheme"). A handle is found
    // there too, by its name.
    guard let givenHandles = givenHandles(node, definition) else { return nil }
    let handles = bodyHandles(node, definition, given: givenHandles)
    let handleParams = Self.handleParams(of: definition)
    let kinds = paramKinds(of: definition)
    var given: [String: (Evaluated, SourceLocation)] = [:]
    for argument in node.arguments where handleParams[argument.slot.name] == nil {
      given[argument.slot.name] = (
        resolved(evaluated(argument.value), kinds[argument.slot.name], at: argument.location),
        argument.location
      )
    }
    for option in node.options where option.declared && handleParams[option.name] == nil {
      let value = option.value.map { evaluated($0) } ?? .value(true)
      given[option.name] = (
        resolved(value, kinds[option.name], at: option.location), option.location
      )
    }
    let parts = name.uppercased().components(separatedBy: "::").dropLast()
    let prefix =
      definition.file == scope.file ? "" : parts.map { $0.lowercased() + "::" }.joined()
    let frame = ExpansionFrame(
      names: scope.names, params: scope.params, file: scope.file, expansion: expansion,
      definition: definition, name: name.uppercased(), at: node.syntax.location,
      tryElses: scope.tryElses, event: scope.event, asName: node.syntax.asName?.literal,
      fromOnly: (scope.fromOnly, topFrom.restrictAll))
    // docs/wrapp/instructions/from.md § "FROM" - a body registered at the top level runs
    // wherever its handler is used, with a target too.
    if definition.topLevel { (scope.fromOnly, topFrom.restrictAll) = (topFrom.passedIDs, true) }
    flow.expansions += 1
    let useFolder = folder
    scope.names = definition.names
    scope.file = definition.file
    scope.params = params(of: definition, given: given, folder: useFolder)
    // docs/wrapp/blocks-and-scope.md § "Lexical scope" - a failure is read only in its
    // TRY's ELSE, never in a body that ELSE uses.
    scope.tryElses = 0
    // Nor is the event of an ON that uses it: the body is given what it needs of it.
    scope.event = nil
    expansion = Expansion(
      id: flow.expansions, via: frame.expansion.via + [frame.name],
      useSites: frame.expansion.useSites + [frame.names],
      uses: frame.expansion.uses + [node.syntax.location],
      expanding: frame.expansion.expanding + [id], code: frame.expansion.code,
      readPrefix: frame.expansion.readPrefix + prefix, handles: handles)
    expansion.aliasKeys = installHandles(handles)
    return frame
  }

  /// A definition's `PARAM`s: each given, checked against its kind, or its default; a
  /// `bool` option left out without one is `false`
  /// (docs/wrapp/instructions/param.md § "PARAM"). One not given with no default was reported by binding. One given a value
  /// known only when reached is checked and resolved where it's worked out, against
  /// `folder`, the use's (the folder of the file planning is in, by default).
  mutating func params(
    of definition: Definition, given: [String: (Evaluated, SourceLocation)],
    folder useFolder: URL? = nil
  ) -> [String: Evaluated] {
    let useFolder = useFolder ?? folder
    var params = definition.params
    for param in (definition.node.syntax.body ?? []).prefix(while: {
      $0.keyword.uppercased() == "PARAM"
    }) {
      let line = ParamLine(param)
      guard let name = line.name else { continue }
      // One of a handle's kind is a handle in the body, not a value
      // (docs/wrapp/instructions/param.md § "PARAM"): the expansion's handles have it.
      if let kind = line.options["kind"].flatMap({ $0 }),
        Schema.HandleKind(rawValue: kind.lowercased()) != nil
      {
        params[name] = nil
        continue
      }
      let (schema, defaultValue) = kind(of: param, "PARAM", value: nil)
      if let (value, at) = given[name] {
        // docs/wrapp/types.md § "Text with a meaning" - checked, and resolved, where
        // it's given: one known only when reached as it's worked out
        // (docs/formats/plan.md § "A launch's nodes" - `given`).
        if case .reached(let expression) = value, let schema {
          var tagged: JSONValue = [
            "given": expression, "schema": schema.json,
            "param": .string("\(definition.name) \(name)"),
          ]
          if Self.holdsPath(schema) {
            tagged = tagged.setting("folder", .string(Self.folderPath(useFolder)))
          }
          params[name] = .reached(tagged)
          continue
        }
        params[name] = checked(value, schema, "\(definition.name) \(name)", at: at)
      } else if let defaultValue {
        params[name] = defaultValue
      } else {
        params[name] = schema?.type == "boolean" ? .value(false) : .unknown
      }
    }
    return params
  }

  /// A bound value worked out where it's written.
  mutating func evaluated(_ value: BoundValue) -> Evaluated {
    switch value {
    case .literal(let value): .value(value)
    case .word(let word): self.value(of: word)
    case .expression(let expression): evaluate(expression)
    }
  }

  /// Ends a use's expansion: planning goes on where it's used, which now has what the
  /// body declared, as declarations with inherited scope are made in the stage using it.
  /// A name the stage has already is declared twice, at the use. A module's instruction
  /// declares its names under the module's name, as the importer names the module's things.
  /// See docs/wrapp/blocks-and-scope.md § "In a `REGISTER` block".
  mutating func endExpansion(_ frame: ExpansionFrame) {
    let declared = scope.names
    let ended = expansion
    let returnedStore = stores.returned.removeValue(forKey: expansion.id)
    scope.names = frame.names
    scope.params = frame.params
    scope.file = frame.file
    scope.tryElses = frame.tryElses
    scope.event = frame.event
    (scope.fromOnly, topFrom.restrictAll) = frame.fromOnly
    expansion = frame.expansion
    let parts = frame.name.components(separatedBy: "::").dropLast()
    let prefix =
      frame.definition.file == scope.file ? "" : parts.map { $0.lowercased() + "::" }.joined()
    // docs/wrapp/instructions/return.md § "RETURN" - a returned handle's name in the body is
    // the body's own, and so is a handle param's.
    let own = returnToCaller(frame, ended: ended, declared: declared).union(ended.aliasKeys)
    for (key, entry) in declared.sorted(by: { $0.key < $1.key })
    where frame.definition.names[key] != entry && !own.contains(key) {
      let name = prefix + key
      if let existing = scope.names[name], existing != entry {
        problems.append(
          Problem(
            check: "declared-twice",
            message:
              "\(frame.name) declares \(Self.shown(key)), which is declared here already: using an "
              + "instruction declares what its body does, so twice in a stage is twice",
            location: frame.at))
        continue
      }
      scope.names[name] = entry
    }
    // docs/wrapp/instructions/return.md § "RETURN" - declared where the caller names it,
    // by its AS name alone.
    if let returnedStore, let name = frame.asName {
      let key = NameKey.value([], "store", name)
      if let existing = scope.names[key], existing != returnedStore {
        problems.append(declaredTwice(frame, "store." + name))
      } else {
        scope.names[key] = returnedStore
        scope.launchNames[returnedStore.id] = scope.readPrefix + name
      }
    }
  }

  /// A custom instruction's use in a build: its body's nodes planned where it's used.
  mutating func planUse(of node: BoundStatement, name: String) async {
    if let code = codeDefinition(named: name) {
      await planCodeUse(node, code: code)
      return
    }
    guard let frame = beginExpansion(node, name: name) else { return }
    // docs/formats/events.md § "The builder's events" - its PARAMs after the
    // use's own events, before its body's.
    noteParams(
      of: frame.definition.node.body ?? [],
      handles: Self.givenHandleNames(node, frame.definition))
    await planNodes(frame.definition.node.body ?? [])
    endExpansion(frame)
  }

  /// `RETURN` in a build: one returning what another instruction returns expands it; one
  /// naming a handle plans nothing; one making a `STORE` plans it; one making another
  /// node plans it, as the caller names it.
  /// See docs/wrapp/instructions/return.md § "RETURN".
  mutating func planReturn(_ node: BoundStatement) async {
    if let use = returnedUse(node) {
      await planUse(of: use, name: use.syntax.keyword.uppercased())
    } else if let made = node.returned, made.name == "STORE" {
      planReturnedStore(node)
    } else if let made = node.returned {
      // The node it makes is planned in the RETURN's own run.
      await planReached(madeNode(node, made), run: recordsRuns ? recorder.current : nil)
    }
  }

  /// The use a `RETURN` of another instruction makes, bound as a use of its own, the
  /// handle it returns named as this body names what it returns.
  func returnedUse(_ node: BoundStatement) -> BoundStatement? {
    guard var syntax = node.returnedUse else { return nil }
    syntax.asName = Word(
      pieces: [.text(Self.returnKey)], text: Self.returnKey, location: syntax.location)
    var use = node
    use.syntax = syntax
    use.meaning = .custom(syntax.keyword.uppercased())
    use.returnedUse = nil
    use.returned = nil
    use.body = nil
    return use
  }

  /// Checks no custom instruction's body uses itself, directly or through others: a cycle
  /// is one error, at the first `REGISTER INSTRUCTION` of it in its file, naming the chain
  /// (docs/execution-model.md § "What may be computed when").
  mutating func checkRecursion() {
    for file in program.files {
      var registers: [(name: String, node: BoundStatement)] = []
      Self.collectRegisters(file.bound.nodes, into: &registers, depth: 0)
      var uses: [String: Set<String>] = [:]
      for (name, node) in registers {
        uses[name, default: []].formUnion(Self.usesIn(node.body ?? [], depth: 0))
      }
      var reported: Set<String> = []
      for (name, node) in registers where !reported.contains(name) {
        guard let chain = Self.cycle(from: name, uses: uses) else { continue }
        reported.formUnion(chain)
        problems.append(
          Problem(
            check: "recursive-instruction",
            message: "the instruction \(name) uses itself, through "
              + (chain + [name]).joined(separator: " › ")
              + ": custom instructions are expanded where they're used, so never recursive",
            location: node.syntax.location))
      }
    }
  }

  /// A file's `REGISTER INSTRUCTION` blocks, in the order written.
  private static func collectRegisters(
    _ nodes: [BoundStatement], into found: inout [(name: String, node: BoundStatement)], depth: Int
  ) {
    guard depth <= Binder.deepest else { return }
    for node in nodes {
      if case .keyword(let keyword) = node.meaning, keyword.name == "REGISTER INSTRUCTION",
        node.body != nil, let name = node.syntax.firstPlainWord?.literal
      {
        found.append((name.uppercased(), node))
      }
      for body in [node.body ?? []] + node.branches {
        collectRegisters(body, into: &found, depth: depth + 1)
      }
    }
  }

  /// The instructions a body uses, its own file's (a module's through `::` can't use the
  /// file importing it), not those of the blocks it registers.
  private static func usesIn(_ nodes: [BoundStatement], depth: Int) -> Set<String> {
    guard depth <= Binder.deepest else { return [] }
    var found: Set<String> = []
    for node in nodes {
      if case .custom(let name) = node.meaning { found.insert(name) }
      if let use = node.returnedUse { found.insert(use.keyword.uppercased()) }
      if case .keyword(let keyword) = node.meaning, keyword.words[0] == "REGISTER" { continue }
      for body in [node.body ?? []] + node.branches {
        found.formUnion(usesIn(body, depth: depth + 1))
      }
    }
    return found
  }

  /// A chain of uses from an instruction back to itself, starting with it, or nil.
  private static func cycle(from start: String, uses: [String: Set<String>]) -> [String]? {
    var seen: Set<String> = []
    var path: [String] = [start]
    func walk(_ name: String) -> Bool {
      for next in (uses[name] ?? []).sorted() {
        if next == start { return true }
        guard uses[next] != nil, seen.insert(next).inserted else { continue }
        path.append(next)
        if walk(next) { return true }
        path.removeLast()
      }
      return false
    }
    return walk(start) ? path : nil
  }
}
