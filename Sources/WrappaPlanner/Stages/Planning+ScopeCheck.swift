import WrappaExtensionKit
import WrappaSyntax

/// What the scope check has worked out: what each file's top level has before each of its
/// nodes, what each stage has at its end, and what's been said about modules.
struct ScopeCheck {
  /// For each file, the names its top level has before each top-level node, and at its end.
  var timelines: [Int: [NameTable]] = [:]
  var stageEnds: [StageKey: NameTable] = [:]
  var visiting: Set<StageKey> = []
  /// For each of the built `.wap` file's stages its top level needs, the top-level node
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
  /// The names only the top level's `FROM` gave it, which the statement being checked may
  /// not read, as it takes effect with a target, where `FROM` is skipped; empty for a step
  /// (docs/wrapp/instructions/from.md § "FROM").
  var fromOnly: Set<String> = []
  /// Whether a body whose steps may run with a target is being checked: an `ON BUILD END`
  /// body's are the target's end steps, and a `REGISTER` block's run wherever its handler
  /// is used, in a stage too.
  var inEndBody = false
  /// The names the built file's top-level `FROM` passed on to its top level: a use of an
  /// instruction among them is skipped with a target, where `FROM` is.
  var rootFromPassedOn: Set<String> = []
}

// The scope check: every stage, every branch and every file, whatever the target, so a
// name's scope is checked as `lint` checks it (docs/cli/lint.md § "What it checks" - every
// stage, instruction, signal, store, lock and input named is declared where it can be
// used, and nothing reads what's declared below it, whether or not a target is given).
// Values are worked out along the run order (Planning+Stages); this checks names only.
//
// - docs/wrapp/blocks-and-scope.md § "Inherited scope"
// - docs/wrapp/blocks-and-scope.md § "Finding a name"
// - docs/wrapp/blocks-and-scope.md § "The top level"
// - docs/wrapp/instructions/use.md § "USE"
extension Planning {
  /// Checks the names of every file read, and every stage in it.
  mutating func checkScopes() {
    for index in program.files.indices {
      checked.declaredLines[index] = Self.declarationLines(program.files[index].tree.nodes)
    }
    findCuts()
    for index in program.files.indices { _ = topLevelNames(of: index) }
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
    var from = TopLevelFrom()
    for node in program.files[file].bound.nodes {
      // A stage sees the top level's own names, never what its FROM passed on
      // (docs/wrapp/instructions/from.md § "FROM").
      timeline.append(names.filter { !from.passedOn.contains($0.key) })
      if case .keyword(let keyword) = node.meaning, keyword.name == "FROM" {
        // The stage FROM names sees the top level as it stands here.
        checked.timelines[file] = timeline
        checkTopLevelFrom(node, file: file, names: &names, from: &from)
        continue
      }
      if Self.isTopLevelStep(node.syntax) { from.stepAt = from.stepAt ?? node.syntax.location }
      checked.fromOnly = from.passedOn
      let before = problems.count
      checkNode(node, file: file, names: &names, params: params, topLevel: true)
      checked.fromOnly = []
      // A module's top-level steps never run, so a name they read through its FROM, which
      // passes nothing on, isn't reported as undeclared.
      if from.reached && program.files[file].isModule && Self.isTopLevelStep(node.syntax) {
        let kept = problems[before...].filter { $0.check != "undeclared-name" }
        problems.removeSubrange(before...)
        problems += kept
      }
    }
    checkLaunchesThroughFrom(file: file, names: names, passedOn: from.passedOn)
    if file == 0 { checked.rootFromPassedOn = from.passedOn }
    timeline.append(names.filter { !from.passedOn.contains($0.key) })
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

  /// Checks a body's nodes in order, adding what they declare.
  mutating func checkBody(
    _ nodes: [BoundStatement], file: Int, names: inout NameTable, params: Set<String>,
    topLevel: Bool
  ) {
    for node in nodes {
      checkNode(node, file: file, names: &names, params: params, topLevel: topLevel)
    }
  }

  /// Checks one node: what it reads, then what it declares.
  mutating func checkNode(
    _ node: BoundStatement, file: Int, names: inout NameTable, params: Set<String>, topLevel: Bool
  ) {
    let syntax = node.syntax
    let isModule = program.files[file].isModule
    // docs/wrapp/instructions/from.md § "FROM" - a step may read a name only FROM gives.
    let restricted = checked.fromOnly
    if !checked.inEndBody && Self.readsAsStep(node) { checked.fromOnly = [] }
    defer { checked.fromOnly = restricted }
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
    _ keyword: Keyword, _ node: BoundStatement, file: Int, names: inout NameTable,
    params: Set<String>,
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
      // (docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block"); a top-level one's reads
      // through FROM once the top level is checked (`checkLaunchesThroughFrom`).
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
      // docs/wrapp/blocks-and-scope.md § "In a `REGISTER` block"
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
      let inEnd = checked.inEndBody
      checked.inEndBody = true
      checkBody(
        node.body ?? [], file: file, names: &inner, params: params.union(own), topLevel: false)
      checked.inEndBody = inEnd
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
      let inEnd = checked.inEndBody
      checked.inEndBody = true
      checkBody(body, file: file, names: &inner, params: params.union(own), topLevel: false)
      checked.inEndBody = inEnd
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
      // is there (docs/wrapp/blocks-and-scope.md § "In an `IF`").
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
        // docs/wrapp/blocks-and-scope.md § "In a `FOR`" - its name is a CONST's, lexically.
        declare(
          NameKey.value([], "const", name), file: file, at: syntax.location, names: &inner,
          what: "const.\(name)")
      }
      checkBody(
        node.body ?? [], file: file, names: &inner, params: params, topLevel: moduleTopLevel)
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
    if keyword.name == "SET", let name = syntax.firstPlainWord?.literal, !params.contains(name) {
      let key = NameKey.value([], "state", name)
      if names[key] == nil {
        problems.append(
          undeclared(
            Lookup(modules: [], namespace: "state", name: name, path: []), file: file,
            at: syntax.location))
      } else if checked.fromOnly.contains(key) {
        problems.append(readOnlyThroughFrom(key, at: syntax.location))
      }
    }
    if keyword.name == "ADD", let source = StageGraph.addSource(syntax),
      let (stage, _) = StagePath.split(source.text),
      resolveStage(stage, file: file, names: names) == nil, !params.contains(stage),
      !Self.throughUnread(stage.components(separatedBy: "::").dropLast(), in: names)
    {
      problems.append(undeclaredStage(stage, at: source.location))
    }
    // docs/wrapp/instructions/use.md § "USE" - lint warns about a module's
    // top-level steps, which never run.
    if moduleTopLevel && Self.treeKeywords.contains(keyword.name) {
      warnings.append(
        Problem(
          check: "module-top-level-step",
          message: "\(keyword.name) at a module's top level never runs: a module's top level "
            + "runs without a tree when it's imported", location: syntax.location))
    }
    // docs/wrapp/syntax.md § "`WITH`: what's attached to a statement"
    if syntax.raw != nil {
      for with in node.branches {
        var inner = names
        checkBody(with, file: file, names: &inner, params: params, topLevel: false)
      }
    }
    if let body = node.body {
      var inner = names
      let inEnd = checked.inEndBody
      let endBlock = keyword.name == "ON BUILD END"
      checked.inEndBody = inEnd || endBlock
      // An ON BUILD END's steps are the module's own build's, never its importer's.
      checkBody(
        body, file: file, names: &inner, params: params, topLevel: moduleTopLevel && endBlock)
      checked.inEndBody = inEnd
    }
  }
}
