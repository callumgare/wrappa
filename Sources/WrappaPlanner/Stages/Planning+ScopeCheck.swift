import WrappaExtensionKit
import WrappaSyntax

/// What the scope check has worked out: what each file's top level has before each of its
/// nodes, what each stage has at its end, and what's been said about modules.
struct ScopeCheck {
  /// For each file, the names its top level has before each top-level node, and at its end.
  var timelines: [Int: [NameTable]] = [:]
  var stageEnds: [StageKey: NameTable] = [:]
  var visiting: Set<StageKey> = []
  /// For each of the built Wrappfile's stages its top level needs, the top-level node
  /// that first needs it, directly or through others: it sees the top level above it.
  var cuts: [StageKey: Int] = [:]
  /// What each module brings to a `USE` of it.
  var exports: [Int: NameTable] = [:]
  /// For each file, the name it first imports each module under.
  var importedAs: [Int: [Int: (name: String, at: SourceLocation)]] = [:]
  /// Each module's params as the first `USE` that writes them all out gives them.
  var writtenValues: [Int: (values: [String: JSONValue], at: SourceLocation)] = [:]
  /// The modules two `USE`s were found to give different values written out.
  var valuesDiffer: Set<Int> = []
  /// For each file, the lines each value is declared on, for saying one read above its
  /// declaration is declared below.
  var declaredLines: [Int: [String: Int]] = [:]
  /// Each custom instruction registered with a block: its body, its file, and the names
  /// and params where it's defined.
  var definitions: [DeclID: ScopeDefinition] = [:]
  /// How deep in `REGISTER` blocks the check is: a custom instruction a body uses is
  /// found where the body is used too, so it's checked when planned.
  var handlerDepth = 0
  /// What `${handler.…}` gives in the `REGISTER` block being checked; nil outside one
  /// that gives it (docs/extensions/extension-points.md § "REGISTER").
  var handlerFields: Set<String>?
  /// The handles each custom instruction's body being checked declares by name, innermost
  /// last, for its `RETURN`.
  var bodyHandles: [Set<String>] = []
}

// The scope check: every stage, every branch and every file, whatever the target, so a
// name's scope is checked as `lint` checks it (docs/cli.md § "What it checks" - every
// stage, instruction, signal, store, lock and input named is declared where it can be
// used, and nothing reads what's declared below it, whether or not a target is given).
// Values are worked out along the run order (Planning+Stages); this checks names only.
//
// - docs/wrappfile/blocks-and-scope.md § "Inherited scope"
// - docs/wrappfile/blocks-and-scope.md § "Finding a name"
// - docs/wrappfile/blocks-and-scope.md § "The top level"
// - docs/modules/overview.md § "Importing"
extension Planning {
  /// Checks the names of every file read, and every stage in it.
  mutating func checkScopes() {
    for index in program.files.indices {
      checked.declaredLines[index] = Self.declarationLines(program.files[index].tree.nodes)
    }
    for index in program.files.indices { _ = topLevelNames(of: index) }
    findCuts()
    for key in graph.order { _ = stageEndNames(key) }
  }

  /// The names a file's top level has before each of its nodes, and at its end, checking
  /// its nodes on the way (once).
  mutating func topLevelNames(of file: Int) -> [NameTable] {
    if let known = checked.timelines[file] { return known }
    // Marked first, so a module reached again while it's checked isn't checked twice.
    checked.timelines[file] = [[:]]
    var names: NameTable = [:]
    var timeline: [NameTable] = []
    let params = fileParams(file)
    for node in program.files[file].bound.nodes {
      timeline.append(names)
      checkNode(node, file: file, names: &names, params: params, topLevel: true)
    }
    timeline.append(names)
    checked.timelines[file] = timeline
    return timeline
  }

  /// The `PARAM`s at the start of a file's top level: a module's, given on its `USE`
  /// (docs/modules/overview.md § "Its params").
  func fileParams(_ file: Int) -> Set<String> {
    Set(
      program.files[file].tree.nodes.prefix { $0.keyword.uppercased() == "PARAM" }
        .compactMap { ParamLine($0).name })
  }

  /// What a module brings to its importer: what its top level has at its end, and its
  /// stages (docs/modules/overview.md § "Its namespace").
  mutating func exports(of module: Int) -> NameTable {
    if let known = checked.exports[module] { return known }
    var names = topLevelNames(of: module).last ?? [:]
    for key in graph.order where key.file == module {
      let info = graph.stages[key]!
      names["stage." + key.name] = NameEntry(
        id: DeclID(module, info.node.syntax.location), stage: key)
    }
    checked.exports[module] = names
    return names
  }

  /// The built Wrappfile's stages its top level needs, each with the first top-level node
  /// that needs it, through `ADD stage://` and what the stages it adds from need in turn
  /// (docs/execution-model.md § "Without one" - a stage it needs runs at the step that
  /// needs it).
  mutating func findCuts() {
    var pending: [(StageKey, Int)] = []
    for (index, node) in program.files[0].bound.nodes.enumerated() {
      for (name, _) in StageGraph.stageSources(in: [node.syntax]) where !name.contains("::") {
        pending.append((StageKey(file: 0, name: name.lowercased()), index))
      }
    }
    while let (key, index) = pending.popLast() {
      guard graph.stages[key] != nil, (checked.cuts[key] ?? Int.max) > index else { continue }
      checked.cuts[key] = index
      pending += graph.ownNeeds(of: key).map { ($0.0, index) }
    }
  }

  /// What a stage has at its end, checking its body (once): what it's built `FROM`, the
  /// top level as it stands where it runs, and its own declarations
  /// (docs/wrappfile/blocks-and-scope.md § "Inherited scope").
  mutating func stageEndNames(_ key: StageKey) -> NameTable {
    if let known = checked.stageEnds[key] { return known }
    guard let info = graph.stages[key], !checked.visiting.contains(key) else { return [:] }
    checked.visiting.insert(key)
    defer { checked.visiting.remove(key) }
    let timeline = topLevelNames(of: key.file)
    // Without a target, a stage the top level needs sees it as it stands at the node that
    // needs it, and lint says so whether or not a target is given; a module's top level
    // has no tree, so its stages see all of it.
    let top = key.file == 0 ? timeline[checked.cuts[key] ?? timeline.count - 1] : timeline.last!
    var names = top
    if let from = info.from, let written = from.literal, !written.contains("/") {
      if let (target, prefix) = resolveStage(written, file: key.file, names: top) {
        let inherited = NameKey.prefixed(stageEndNames(target), prefix)
        merge(inherited, into: &names, at: info.node.syntax.location)
      } else if !Self.throughUnread(written.components(separatedBy: "::").dropLast(), in: top) {
        problems.append(undeclaredStage(written, at: from.location))
      }
    }
    checkBody(
      info.node.body ?? [], file: key.file, names: &names, params: fileParams(key.file),
      topLevel: false)
    checked.stageEnds[key] = names
    return names
  }

  /// Names merged in, as a stage built `FROM` another starts with the top level's and its
  /// parent's: one name for two declarations is declared twice.
  mutating func merge(_ other: NameTable, into names: inout NameTable, at location: SourceLocation)
  {
    for (key, entry) in other.sorted(by: { $0.key < $1.key }) {
      if let existing = names[key], existing.id != entry.id {
        problems.append(
          Problem(
            check: "declared-twice",
            message: "\(key) is declared twice in what this stage has: in the stage it's built "
              + "FROM, and above where it runs", location: location))
        continue
      }
      names[key] = entry
    }
  }

  /// The stage a name written in a `FROM` or a `stage://` path names, with what its
  /// names are written in front of here: one of the file's own, found anywhere in it; a
  /// module's, through its module's name (`engine::base`), once its `USE` is above; or
  /// one a module imported `DIRECTLY` brings.
  func resolveStage(_ written: String, file: Int, names: NameTable) -> (StageKey, String)? {
    let parts = written.components(separatedBy: "::")
    if parts.count == 1, graph.stages[StageKey(file: file, name: written.lowercased())] != nil {
      return (StageKey(file: file, name: written.lowercased()), "")
    }
    guard let stage = names[NameKey.stage(written)]?.stage else { return nil }
    let prefix = parts.dropLast().map { $0.lowercased() + "::" }.joined()
    return (stage, stage.file == file ? "" : prefix)
  }

  func undeclaredStage(_ written: String, at location: SourceLocation) -> Problem {
    Problem(
      check: "undeclared-name",
      message: "no stage \(written) is declared here: "
        + (written.contains("::")
          ? "a module's stage is named through a USE above it"
          : "a stage is a STAGE of this file, or of a module imported DIRECTLY"),
      location: location)
  }

  /// Checks a body's nodes in order, adding what they declare.
  mutating func checkBody(
    _ nodes: [BoundNode], file: Int, names: inout NameTable, params: Set<String>, topLevel: Bool
  ) {
    for node in nodes {
      checkNode(node, file: file, names: &names, params: params, topLevel: topLevel)
    }
  }

  /// Checks one node: what it reads, then what it declares.
  mutating func checkNode(
    _ node: BoundNode, file: Int, names: inout NameTable, params: Set<String>, topLevel: Bool
  ) {
    let syntax = node.syntax
    let isModule = program.files[file].isModule
    switch node.meaning {
    case .custom(let name), .unchecked(let name):
      checkReads(syntax, file: file, names: names, params: params)
      if case .custom = node.meaning {
        declareUse(name, syntax, file: file, names: &names)
      }
      if case .custom = node.meaning, names[NameKey.instruction(name)] == nil,
        checked.handlerDepth == 0,
        !Self.throughUnread(name.components(separatedBy: "::").dropLast(), in: names)
      {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: "\(syntax.keyword) isn't registered here: an instruction is used below its "
              + "REGISTER, in the stage that registers it, one built FROM it, or below the "
              + "top level's", location: syntax.location))
      }
      return
    case .unknown:
      return
    case .keyword(let keyword):
      checkKeyword(
        keyword, node, file: file, names: &names, params: params,
        topLevel: topLevel && isModule)
    }
  }

  // swiftlint:disable:next function_body_length cyclomatic_complexity
  private mutating func checkKeyword(
    _ keyword: Keyword, _ node: BoundNode, file: Int, names: inout NameTable, params: Set<String>,
    topLevel moduleTopLevel: Bool
  ) {
    let syntax = node.syntax
    switch keyword.name {
    case "STAGE", "PARAM":
      // A stage is checked on its own; a PARAM is its signature's.
      return
    case "LAUNCH" where syntax.body != nil:
      // A launch starts from the build's end, and keeps what it declares to itself: it's
      // checked when the target is planned, from its end
      // (docs/wrappfile/blocks-and-scope.md § "In a `LAUNCH` block").
      return
    case "SIGNAL":
      checkReads(syntax, file: file, names: names, params: params)
      return
    case "REGISTER INSTRUCTION":
      guard let name = syntax.firstPlainWord?.literal else { return }
      declare(
        NameKey.instruction(name), file: file, at: syntax.location, names: &names,
        what: "the instruction \(name.uppercased())")
      // What the body reads comes from where it's defined, and its own declarations are
      // made in the stage using it.
      // docs/wrappfile/blocks-and-scope.md § "In a `REGISTER` block"
      var inner = names
      let own = Set(
        (syntax.body ?? []).prefix { $0.keyword.uppercased() == "PARAM" }
          .compactMap { ParamLine($0).name })
      let id = DeclID(file, syntax.location)
      if names[NameKey.instruction(name)]?.id == id {
        checked.definitions[id] = ScopeDefinition(
          node: node, file: file, names: names, params: params.union(own))
      }
      checked.handlerDepth += 1
      let fields = checked.handlerFields
      checked.handlerFields = nil
      checked.bodyHandles.append(Binder.handleNames(in: syntax.body ?? [], depth: 0))
      checkBody(
        node.body ?? [], file: file, names: &inner, params: params.union(own), topLevel: false)
      checked.bodyHandles.removeLast()
      checked.handlerFields = fields
      checked.handlerDepth -= 1
      return
    case "REGISTER EDITOR":
      checkReads(syntax, file: file, names: names, params: params)
      checkEditorRegistration(syntax, file: file, names: &names)
      return
    case "REGISTER MOUNT-TYPE", "REGISTER WATCHABLE":
      checkSignedRegistration(keyword.name, syntax, file: file, names: &names)
      return
    case "REGISTER TOOL":
      // docs/extensions/extension-points.md § "REGISTER TOOL" - <name> is registered as an
      // instruction's is, so one file's two of a name are declared twice.
      if let name = syntax.firstPlainWord?.literal {
        declare(
          "tool." + name.lowercased(), file: file, at: syntax.location, names: &names,
          what: "the tool \(name)")
      }
      return
    case "REGISTER PATH-SCHEME", "REGISTER UNPACKER", "REGISTER COMMAND-RUNNER":
      checkReads(syntax, file: file, names: names, params: params)
      checkRegistration(keyword, node, file: file, names: &names)
      guard let body = node.body else { return }
      // docs/extensions/extension-points.md § "REGISTER" - `${handler.…}` is the block's
      // own, each extension point's fields; a runner's PARAMs are its options
      // (docs/extensions/extension-points.md § "Its options").
      var inner = names
      let fields = checked.handlerFields
      checked.handlerFields = Registration.fields(keyword.name)
      checked.handlerDepth += 1
      let own = Set(
        body.prefix { $0.syntax.keyword.uppercased() == "PARAM" }.compactMap {
          ParamLine($0.syntax).name
        })
      checkBody(body, file: file, names: &inner, params: params.union(own), topLevel: false)
      checked.handlerDepth -= 1
      checked.handlerFields = fields
      return
    case _ where keyword.words[0] == "REGISTER":
      // Another extension point's handler: its own checks were made above, or are its
      // signature's, asked when the file is loaded.
      return
    case "USE":
      checkUse(node, file: file, names: &names, params: params)
      return
    case "IF":
      if let condition = syntax.expression { checkReads(condition, names: names, params: params) }
      for branch in syntax.branches {
        if let condition = branch.expression {
          checkReads(condition, names: names, params: params)
        }
      }
      // Each branch starts from what's above it; after the IF, what any branch declared
      // is there (docs/wrappfile/blocks-and-scope.md § "In an `IF`").
      var after = names
      for body in [node.body ?? []] + node.branches {
        var branch = names
        checkBody(body, file: file, names: &branch, params: params, topLevel: moduleTopLevel)
        for (key, entry) in branch where after[key] == nil { after[key] = entry }
      }
      names = after
      return
    case "FOR":
      if let list = syntax.expression { checkReads(list, names: names, params: params) }
      var inner = names
      if let name = syntax.firstPlainWord?.literal {
        // docs/wrappfile/blocks-and-scope.md § "In a `FOR`" - its name is a CONST's, lexically.
        declare(
          NameKey.value([], "const", name), file: file, at: syntax.location, names: &inner,
          what: "const.\(name)")
      }
      checkBody(node.body ?? [], file: file, names: &inner, params: params, topLevel: false)
      return
    case "LAYER-HINT":
      checkBody(
        node.body ?? [], file: file, names: &names, params: params, topLevel: moduleTopLevel)
      return
    default:
      break
    }
    checkReads(syntax, file: file, names: names, params: params)
    // docs/modules/overview.md § "Importing" - a module declares no INPUTs.
    checkHandles(keyword, node, file: file, names: &names, params: params)
    if keyword.name == "INPUT" && program.files[file].isModule {
      problems.append(
        Problem(
          check: "input-in-module",
          message: "a module declares no INPUT: it's given values by its importer, as PARAMs "
            + "given on its USE", location: syntax.location))
    }
    if ["INPUT", "CONST", "STATE"].contains(keyword.name), let name = syntax.firstPlainWord?.literal
    {
      let namespace = keyword.name.lowercased()
      declare(
        NameKey.value([], namespace, name), file: file, at: syntax.location, names: &names,
        what: "\(namespace).\(name)")
    }
    if keyword.name == "SET", let name = syntax.firstPlainWord?.literal,
      names[NameKey.value([], "state", name)] == nil, !params.contains(name)
    {
      problems.append(
        undeclared(
          Lookup(modules: [], namespace: "state", name: name, path: []), file: file,
          at: syntax.location))
    }
    if keyword.name == "ADD", let source = StageGraph.addSource(syntax),
      let (stage, _) = StagePath.split(source.text),
      resolveStage(stage, file: file, names: names) == nil, !params.contains(stage),
      !Self.throughUnread(stage.components(separatedBy: "::").dropLast(), in: names)
    {
      problems.append(undeclaredStage(stage, at: source.location))
    }
    // docs/wrappfile/blocks-and-scope.md § "The top level" - lint warns about a module's
    // top-level steps, which never run.
    if moduleTopLevel && Self.treeKeywords.contains(keyword.name) {
      warnings.append(
        Problem(
          check: "module-top-level-step",
          message: "\(keyword.name) at a module's top level never runs: a module's top level "
            + "runs without a tree when it's imported", location: syntax.location))
    }
    if let body = node.body {
      var inner = names
      checkBody(body, file: file, names: &inner, params: params, topLevel: false)
    }
  }
}
