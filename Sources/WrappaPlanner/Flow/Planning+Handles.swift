import WrappaExtensionKit
import WrappaSyntax

// Handles a custom instruction's body names by names of its own: a `PARAM` of a handle's
// kind, given a handle by its name where the instruction is used, and the handle it
// returns, named by the use's `AS`.
// - docs/wrappfile/instructions.md § "PARAM" - a PARAM of a handle's kind is a handle in
//   the body, under its name; it's given by a handle's name, and has no default
// - docs/wrappfile/instructions.md § "RETURN"
// - docs/wrappfile/blocks-and-scope.md § "Lexical scope"
extension Planning {
  /// What a body calls the handle a `RETURN` makes, or a use another instruction returns
  /// gives it: a name no Wrappfile can write.
  static let returnKey = "return#"

  /// A custom instruction's `PARAM`s of a handle's kind take no `--default`: each is given
  /// by a handle's name where it's used (docs/wrappfile/instructions.md § "PARAM").
  mutating func checkHandleDefaults(_ body: [BoundNode]) {
    for param in body.prefix(while: { $0.syntax.keyword.uppercased() == "PARAM" }) {
      let line = ParamLine(param.syntax)
      guard let kind = line.options["kind"].flatMap({ $0 }),
        Schema.HandleKind(rawValue: kind.lowercased()) != nil, line.options["default"] != nil
      else { continue }
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "PARAM \(line.name ?? "") --kind=\(kind) has no --default: a handle is given "
            + "by its name where the instruction is used", location: param.syntax.location))
    }
  }

  /// A definition's `PARAM`s of a handle's kind, by name.
  static func handleParams(of definition: Definition) -> [String: Schema.HandleKind] {
    var found: [String: Schema.HandleKind] = [:]
    for param in (definition.node.syntax.body ?? []).prefix(while: {
      $0.keyword.uppercased() == "PARAM"
    }) {
      let line = ParamLine(param)
      guard let name = line.name, let kind = line.options["kind"].flatMap({ $0 }),
        let handle = Schema.HandleKind(rawValue: kind.lowercased())
      else { continue }
      found[name] = handle
    }
    return found
  }

  /// The handles given to a use's `PARAM`s of a handle's kind, each found where the use
  /// is; nil when one names nothing of its kind, which is reported.
  mutating func givenHandles(_ node: BoundNode, _ definition: Definition)
    -> [String: HandleAlias]?
  {
    let kinds = Self.handleParams(of: definition)
    guard !kinds.isEmpty else { return [:] }
    var given: [(String, BoundValue?, SourceLocation)] = node.arguments.map {
      ($0.slot.name, $0.value, $0.location)
    }
    given += node.options.filter(\.declared).map { ($0.name, $0.value, $0.location) }
    var found: [String: HandleAlias] = [:]
    var good = true
    for (name, value, location) in given {
      guard let kind = kinds[name] else { continue }
      // A `${…}` given was reported by binding: a handle is written by its name, bare.
      guard case .literal(.string(let text))? = value else {
        good = false
        continue
      }
      if let alias = handle(text, kind, for: "\(definition.name) \(name)", at: location) {
        found[name] = alias
      } else {
        good = false
      }
    }
    return good ? found : nil
  }

  /// The handle a name written where a use is stands for, of the kind a `PARAM` takes:
  /// one a body there names by a name of its own, or one declared there. Nil when there's
  /// none, reported as `wrong-kind` when it names a handle of another kind, otherwise as
  /// `undeclared-name`, but where what's declared isn't known.
  mutating func handle(
    _ text: String, _ kind: Schema.HandleKind, for slot: String, at location: SourceLocation
  ) -> HandleAlias? {
    if var alias = scope.handles[text] {
      if alias.kind == nil || alias.kind == kind {
        alias.kind = kind
        alias.isParam = true
        // One the body returns is declared in its names, by its own name.
        if alias.entry == nil { alias.entry = declaredHandle(text, kind)?.entry }
        return alias
      }
      problems.append(wrongHandle(text, slot, kind, alias.kind!, at: location))
      return nil
    }
    if let alias = declaredHandle(text, kind) { return alias }
    if let other = Schema.HandleKind.allCases.first(where: {
      $0 != kind && declaredHandle(text, $0) != nil
    }) {
      problems.append(wrongHandle(text, slot, kind, other, at: location))
      return nil
    }
    let parts = text.components(separatedBy: "::")
    let unknown =
      ([.process, .mount].contains(kind) && processes.unknown)
      || Self.throughUnread(parts.dropLast(), in: scope.names)
    if !unknown {
      problems.append(
        Problem(
          check: "undeclared-name",
          message: "\(slot) takes a \(kind.rawValue): no \(kind.rawValue) \(text) is declared "
            + "here", location: location))
    }
    return nil
  }

  private func wrongHandle(
    _ text: String, _ slot: String, _ kind: Schema.HandleKind, _ other: Schema.HandleKind,
    at location: SourceLocation
  ) -> Problem {
    Problem(
      check: "wrong-kind",
      message: "\(slot) takes a \(kind.rawValue), and \(text) is a \(other.rawValue)",
      location: location)
  }

  /// A handle of a kind declared where planning is, by its name there.
  private func declaredHandle(_ text: String, _ kind: Schema.HandleKind) -> HandleAlias? {
    let parts = text.components(separatedBy: "::")
    let modules = Array(parts.dropLast())
    switch kind {
    case .process:
      let started =
        flow.inLaunch ? flow.launchStarted.contains(text) : processes.started.contains(text)
      guard modules.isEmpty, started || processes.failedHandles.contains(text) else { return nil }
      return HandleAlias(kind: kind, name: text, entry: nil, isParam: true)
    case .mount:
      guard modules.isEmpty,
        processes.mounted.contains(text) || processes.failedHandles.contains(text)
      else { return nil }
      return HandleAlias(kind: kind, name: text, entry: nil, isParam: true)
    case .stage:
      guard let (key, _) = resolveStage(text, file: scope.file, names: scope.names),
        let info = graph.stages[key]
      else { return nil }
      return HandleAlias(
        kind: kind, name: text,
        entry: NameEntry(id: DeclID(key.file, info.node.syntax.location), stage: key),
        isParam: true)
    case .state, .signal, .store, .lock:
      guard let entry = scope.names[NameKey.value(modules, kind.rawValue, parts.last!)] else {
        return nil
      }
      // A state is read in a launch by the name it's declared under where it's given.
      return HandleAlias(
        kind: kind,
        name: scope.readPrefix + modules.map { $0.lowercased() + "::" }.joined()
          + parts.last!, entry: entry, isParam: true)
    }
  }

  /// The handles a use's body names by names of its own, worked out where it's used: its
  /// params', and the one it returns, by the name the use's `AS` gives it there (none
  /// without one).
  mutating func bodyHandles(
    _ node: BoundNode, _ definition: Definition, given: [String: HandleAlias]
  ) -> [String: HandleAlias] {
    var handles = given
    let asName = node.syntax.asName?.literal
    let body = definition.node.body ?? []
    for (returned, kind) in returns(in: body, names: definition.names)
    where handles[returned] == nil {
      var alias = HandleAlias(kind: kind, name: nil, entry: nil, isParam: false)
      // Without an AS, it has a name of the use's own, the plan's, which no Wrappfile can
      // write: the body still names it by its own (clarified 2026-12-11).
      let unnamed = "\(definition.name.lowercased())#\(flow.expansions + 1)"
      switch kind {
      case .process?, .mount?, nil:
        // Named as the caller names it; a name the caller's body gives it of its own is
        // that one's.
        alias.name = asName.map { scope.handles[$0]?.name ?? $0 } ?? unnamed
      default:
        alias.name =
          asName.map { scope.handles[$0]?.name ?? scope.readPrefix + $0 }
          ?? scope.readPrefix + unnamed
      }
      handles[returned] = alias
    }
    return handles
  }

  /// The names a body's `RETURN`s give what they return, with its kind where it's known:
  /// a handle's own name, or ``returnKey`` for a node made, or a use's, whose kind is what
  /// its instruction returns (worked out first, as nothing recurses).
  func returns(in body: [BoundNode], names: NameTable, depth: Int = 0)
    -> [(String, Schema.HandleKind?)]
  {
    var found: [(String, Schema.HandleKind?)] = []
    func walk(_ nodes: [BoundNode], depth: Int) {
      guard depth <= Binder.deepest, let last = nodes.last else { return }
      guard case .keyword(let keyword) = last.meaning else { return }
      if keyword.name == "IF" {
        for branch in [last.body ?? []] + last.branches { walk(branch, depth: depth + 1) }
        return
      }
      guard keyword.name == "RETURN" else { return }
      var kind = Binder.returnedKind(last, in: body) {
        returnedKind(ofUse: $0, names: names, depth: depth)?.rawValue
      }.flatMap(Schema.HandleKind.init(rawValue:))
      if let stated = Binder.statedKind(last.syntax) { kind = Schema.HandleKind(rawValue: stated) }
      if last.returned != nil || last.returnedUse != nil {
        found.append((Self.returnKey, kind))
      } else if let name = last.syntax.firstPlainWord?.literal {
        found.append((name, kind))
      }
    }
    walk(body, depth: depth)
    return found
  }

  /// The kind of handle a use of an instruction returns, found by its name where the body
  /// using it is defined: a block's from its `RETURN`, a code instruction's from its
  /// signature, worked out first, as nothing recurses; nil when it can't be told.
  func returnedKind(ofUse name: String, names: NameTable, depth: Int) -> Schema.HandleKind? {
    guard depth < Binder.deepest, let id = names[NameKey.instruction(name)]?.id,
      let definition = flow.definitions[id]
    else { return nil }
    if let code = definition.code { return code.signature?.returns?.handleKind }
    return returns(in: definition.node.body ?? [], names: definition.names, depth: depth + 1)
      .compactMap(\.1).first
  }

  /// The name the plan knows a process or mount by that a body names by a name of its
  /// own: a param's, or the one it returns, which has none when the use gives no `AS`.
  func planName(_ written: String) -> String? {
    guard let alias = scope.handles[written],
      alias.kind == nil || alias.kind == .process || alias.kind == .mount
    else { return written }
    return alias.name
  }

  /// A step's process or mount, as the plan names it: the `AS` name it gives, and the one
  /// a `STOP`, `WAIT` or `UNMOUNT` names, rewritten.
  /// docs/wrappfile/blocks-and-scope.md § "Lexical scope" - a body names a process or
  /// mount it's given, or returns, by a name of its own; the plan, by the caller's.
  func planNames(_ step: inout PlannedStep, asName written: String?) -> String? {
    if ["STOP", "WAIT", "UNMOUNT"].contains(step.keyword),
      let name = step.arguments.first?.stringValue, let renamed = planName(name), renamed != name
    {
      step.arguments[0] = .string(renamed)
    }
    return written.flatMap(planName)
  }

  /// A `RETURN LOCK` with no `--key`, reported: as a returned store's, a returned lock's
  /// key says which it is, the caller's `AS` name being only its name there
  /// (docs/wrappfile/stores.md § "A returned store").
  mutating func keylessReturnedLock(_ name: String, _ options: KindOptions, at node: Node)
    -> Bool
  {
    guard name == Self.returnKey && options["key"] == nil else { return false }
    problems.append(
      Problem(
        check: "store-key-needed",
        message: "RETURN LOCK gives its --key: the caller's AS name is only its name in the "
          + "caller's file", location: node.location))
    return true
  }

  /// The name a launch knows a state by that a body names by its name: one it's given or
  /// returns is the caller's (`mode`, `tools::mode`), as are its own declared states.
  func stateLaunchName(_ written: String) -> String {
    if let alias = scope.handles[written], alias.kind == .state, let name = alias.name {
      return name
    }
    if let id = scope.declaration([], "state", written), let name = scope.launchNames[id] {
      return name
    }
    return scope.readPrefix + written
  }

  /// The name the plan knows a signal by that a body declares: the caller's, for the one
  /// it returns.
  func signalPlanName(_ written: String) -> String {
    if let alias = scope.handles[written], alias.kind == .signal, !alias.isParam,
      let name = alias.name
    {
      return name
    }
    return scope.readPrefix + written
  }

  /// The names the body's handles are given in its names: each param's of a declared
  /// kind under its own name, standing for what it was given. Their keys, which are the
  /// body's own.
  mutating func installHandles(_ handles: [String: HandleAlias]) -> Set<String> {
    var keys: Set<String> = []
    for (name, alias) in handles where alias.isParam {
      guard let kind = alias.kind, let entry = alias.entry else { continue }
      let key =
        kind == .stage ? NameKey.stage(name) : NameKey.value([], kind.rawValue, name)
      scope.names[key] = entry
      keys.insert(key)
    }
    return keys
  }

  /// `RETURN <a node that makes one>`: the node, planned as written in the body, named by
  /// ``returnKey``, as the use's `AS` names it in the caller.
  func madeNode(_ node: BoundNode, _ made: Keyword) -> BoundNode {
    var planned = node
    planned.meaning = .keyword(made)
    planned.returned = nil
    planned.syntax.keyword = made.name
    let name = Word(
      pieces: [.text(Self.returnKey)], text: Self.returnKey, location: node.syntax.location)
    if ["START", "MOUNT"].contains(made.name) {
      planned.syntax.asName = name
    } else if made.namesFirst {
      planned.syntax.items.insert(.word(name), at: 0)
    }
    return planned
  }

  /// A use's end, for what its body returns: the caller has it under the use's `AS`, a
  /// declared one's in its names, a param's process or mount by what it was given.
  /// The body's own names for them, to leave out of what it declares.
  mutating func returnToCaller(
    _ frame: ExpansionFrame, ended: Expansion, declared: NameTable
  ) -> Set<String> {
    var own: Set<String> = []
    let body = frame.definition.node.body ?? []
    for (returned, kind) in returns(in: body, names: frame.definition.names) {
      // Only the returned node's kind: another kind's of the same name is declared as the
      // body's other declarations are.
      let kinds: [Schema.HandleKind] =
        kind.map { [.signal, .state, .lock, .store].contains($0) ? [$0] : [] }
        ?? [.signal, .state, .lock, .store]
      for kind in kinds {
        let key = NameKey.value([], kind.rawValue, returned)
        guard let entry = declared[key] else { continue }
        own.insert(key)
        // Whatever the caller names it by, a launch knows it by one name: the caller's for
        // one the body declares, the name it has where it was given for a param's.
        if let name = ended.handles[returned]?.name { scope.launchNames[entry.id] = name }
        guard let asName = frame.asName else { continue }
        // docs/wrappfile/blocks-and-scope.md § "Finding a name" - declared in the caller as
        // if it had declared it, so never shadowing one of its name (clarified 2026-12-11).
        let callerKey = NameKey.value([], kind.rawValue, asName)
        if let existing = scope.names[callerKey], existing != entry {
          problems.append(declaredTwice(frame, kind.rawValue + "." + asName))
          continue
        }
        // docs/wrappfile/states-and-signals.md § "Declaring a signal" - a signal and a
        // state are never named alike, a returned one's AS name as a declared one's.
        let other = kind == .signal ? "state" : kind == .state ? "signal" : nil
        if let other, isDeclared(other, asName) {
          problems.append(
            Problem(
              check: "signal-and-state-share-name",
              message: "\(frame.name) AS \(asName): it returns a \(kind.rawValue), and a "
                + "\(other) is named \(asName) here already: a signal and a state are never "
                + "named alike", location: frame.at))
        }
        scope.names[callerKey] = entry
      }
      let stage = NameKey.stage(returned)
      if let entry = declared[stage], ended.handles[returned] != nil {
        own.insert(stage)
        if let asName = frame.asName { scope.names[NameKey.stage(asName)] = entry }
      }
      // A process or mount the body was given, returned: the caller names it by its AS.
      if [.process, .mount, nil].contains(kind), let alias = ended.handles[returned],
        let asName = frame.asName, alias.name != nil,
        alias.name != (scope.handles[asName]?.name ?? asName)
      {
        var handle = alias
        handle.isParam = false
        expansion.handles[asName] = handle
      }
    }
    return own
  }

  /// A use's `AS` name, declared where it's used already.
  func declaredTwice(_ frame: ExpansionFrame, _ shown: String) -> Problem {
    Problem(
      check: "declared-twice",
      message: "\(frame.name) AS \(frame.asName ?? ""): \(shown) is declared here already, and "
        + "what a use returns is declared under its AS name as if the caller declared it",
      location: frame.at)
  }
}
