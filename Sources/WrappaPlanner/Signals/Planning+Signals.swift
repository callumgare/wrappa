import WrappaExtensionKit
import WrappaSyntax

// Signals, `ON`, `TRIGGER` and `ON BUILD END` along the run order:
// - docs/wrapp/states-and-signals.md § "Signals"
// - docs/wrapp/states-and-signals.md § "Its signals"
// - docs/wrapp/states-and-signals.md § "Where `ON` can be written"
// - docs/building/planning.md § "Its schema" - `signals`, `build-end`
extension Planning {
  var signalContext: SignalContext {
    SignalContext(
      names: scope.names, params: scope.params, file: scope.file, expansion: expansion)
  }

  /// The stage being planned, as the plan names it; nil for a top level.
  var stageDisplay: String? { stage.map { graph.stages[$0]!.display } }

  static func signalKey(_ id: DeclID) -> String {
    "\(id.file):\(id.line):\(id.column)#\(id.expansion)"
  }

  /// Runs `body` with names and params as they are where something was written.
  mutating func within<T>(_ context: SignalContext, _ body: (inout Planning) -> T) -> T {
    let saved = (scope.names, scope.params, scope.file, expansion)
    scope.names = context.names
    scope.params = context.params
    scope.file = context.file
    expansion = context.expansion
    let result = body(&self)
    (scope.names, scope.params, scope.file, expansion) = saved
    return result
  }

  /// The signal a name written bare stands for here (`copying`, `wine::busy`); nil when
  /// it names none, which is reported, or its declaration failed.
  mutating func signalDecl(named written: String, at location: SourceLocation) -> SignalDecl? {
    let parts = written.components(separatedBy: "::")
    let key = NameKey.value(Array(parts.dropLast()), "signal", parts.last!)
    guard let entry = scope.names[key] else {
      problems.append(
        Problem(
          check: "undeclared-name",
          message: "no signal \(written) is declared here: a SIGNAL declares one, above where "
            + "it's named", location: location))
      return nil
    }
    checkThroughFrom(key, at: location)
    let decl = signals.decls[Self.signalKey(entry.id)]
    if let decl { noteLaunchSignal(decl) }
    return decl
  }

  // MARK: SIGNAL

  /// `SIGNAL`: its parameters, watcher and fields, its data's schema, and, for one with no
  /// parameters, its watcher armed from here (docs/wrapp/instructions/signal.md § "SIGNAL").
  mutating func planSignal(_ node: BoundStatement) async {
    let syntax = node.syntax
    guard let name = syntax.firstPlainWord?.literal else { return }
    if isDeclared("signal", name) {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "signal.\(name) is declared already: a SIGNAL is declared once",
          location: syntax.location))
      return
    }
    // docs/wrapp/states-and-signals.md § "Declaring a signal" - a signal and a state
    // are never named alike.
    if isDeclared("state", name) {
      problems.append(
        Problem(
          check: "signal-and-state-share-name",
          message: "SIGNAL \(name): a state is named \(name) here already, and a signal and a "
            + "state are never named alike", location: syntax.location))
    }
    if declaresInLoop("SIGNAL", at: syntax.location) { return }
    let id = declID(syntax.location)
    let parts = signalParts(node)
    let (params, fields, written, manual) = (
      parts.params, parts.fields, parts.watcher, parts.manual
    )
    guard manual || written != nil else { return }
    let key = Self.signalKey(id)
    var decl = SignalDecl(
      key: key, id: id, name: signalPlanName(name), params: params, watcher: written,
      fields: fields, planned: nil, schema: [:], fieldKinds: [:], fieldDefaults: [:],
      context: signalContext, at: syntax.location, onAt: parts.onAt)
    // Its watcher worked out here: where it's armed for one with no parameters, and to
    // check it, and find its own fields, for one with.
    var own: [(String, Schema)] = []
    if let written {
      if let planned = await armedWatcher(decl, written: written) {
        decl.planned = planned
        own = Self.ownFields(planned)
        // docs/wrapp/states-and-signals.md § "Declaring a signal" - one armed at the
        // top level whose watcher reads the tree can't exist there.
        // A launch's is armed in the launch, which has no tree.
        if params.isEmpty && stage == nil && planned.readsTree && !flow.inLaunch {
          problems.append(topLevelReadsTree(at: syntax.location))
        }
      }
    }
    (decl.schema, decl.fieldKinds, decl.fieldDefaults) = Self.dataSchema(own: own, fields: fields)
    scope.names[NameKey.value([], "signal", name)] = NameEntry(id: id)
    scope.signalFields[id] = (own.map(\.0) + fields.map(\.name)).reduce(into: []) {
      if !$0.contains($1) { $0.append($1) }
    }
    signals.decls[key] = decl
    // docs/wrapp/states-and-signals.md § "Where `ON` can be written" - a launch's own
    // signals are armed as the launch runs, never by the build.
    if flow.inLaunch { return }
    if !signals.order.contains(key) { signals.order.append(key) }
    if manual { signals.lasting[key] = signals.lasting[key] ?? [] }
    if params.isEmpty, let planned = decl.planned {
      arm(PlannedArming(key: key, name: decl.name, watcher: planned, wholeBuild: stage == nil))
    }
  }

  /// A `SIGNAL`'s parts: its `PARAM`s, its `FIELD`s, its watcher as written, and whether
  /// it's `MANUAL TRIGGER`, from its block or its one line.
  mutating func signalParts(_ node: BoundStatement) -> SignalParts {
    guard let body = node.body else {
      let written = WatcherWords(
        node.syntax.items, at: node.syntax.location, skipping: 2, ownOptions: [])
      return written?.isManual == true
        ? SignalParts(manual: true) : SignalParts(watcher: written)
    }
    var params: [SignalParam] = []
    var fields: [SignalField] = []
    var written: WatcherWords?
    var manual = false
    var onAt: SourceLocation?
    for child in body where child.isWellFormed {
      switch child.syntax.keyword.uppercased() {
      case "PARAM": params.append(signalParam(child.syntax))
      case "FIELD": if let field = signalField(child.syntax) { fields.append(field) }
      case "ON MANUAL TRIGGER":
        manual = true
        onAt = child.syntax.location
      case "ON":
        written = WatcherWords(child.syntax.items, at: child.syntax.location, ownOptions: [])
        onAt = child.syntax.location
      default: break
      }
    }
    return SignalParts(
      params: params, fields: fields, watcher: written, manual: manual, onAt: onAt)
  }

  /// A watcher armed where the run order reaches it, in the tree of the stage it's in, and
  /// again in each stage built `FROM` it, while those are built.
  /// See docs/wrapp/states-and-signals.md § "Arming a signal".
  mutating func arm(_ arming: PlannedArming) {
    var arming = arming
    arming.stage = stageDisplay
    signals.pending.append(.arm(arming))
    if !arming.wholeBuild { armings.append(arming) }
  }

  func topLevelReadsTree(at location: SourceLocation) -> Problem {
    Problem(
      check: "top-level-watcher-reads-tree",
      message: "this watcher reads the tree, and is armed at the top level, which has none with "
        + "a target: declare it in a stage, or give it a parameter so a step arms it",
      location: location)
  }

  /// A signal's watcher worked out where it's armed: with its parameter of kind `process`
  /// read as `param.<name>`, known as the step runs, and the others their defaults.
  mutating func armedWatcher(_ decl: SignalDecl, written: WatcherWords? = nil) async
    -> PlannedWatcher?
  {
    guard let written = written ?? decl.watcher else { return nil }
    var params = decl.context.params
    var processParams: Set<String> = []
    for param in decl.params {
      if param.isProcess { processParams.insert(param.name) }
      // One with no default can't be given by a step, which gives only a process, and is
      // reported there.
      params[param.name] =
        param.isProcess || param.value == nil
        ? .reached(["read": .string("param.\(param.name)")]) : param.value!
    }
    // As `within` does, with names and params as they are where it was written: its path
    // may be resolved, which is asked.
    let saved = (scope.names, scope.params, scope.file, expansion, scope.reachedAllowed)
    scope.names = decl.context.names
    scope.params = params
    scope.file = decl.context.file
    expansion = decl.context.expansion
    scope.reachedAllowed = true
    let planned = await watcher(written, WatcherScope(processParams: processParams))
    (scope.names, scope.params, scope.file, expansion, scope.reachedAllowed) = saved
    return planned
  }

  mutating func signalParam(_ node: Node) -> SignalParam {
    let line = ParamLine(node)
    let kind = line.options["kind"].flatMap { $0 }
    if kind == Schema.HandleKind.process.rawValue {
      return SignalParam(
        name: line.name ?? "", isProcess: true, value: nil, at: node.location,
        written: writtenLine(node))
    }
    let (_, defaultValue) =
      kind.flatMap(Schema.HandleKind.init(rawValue:)) == nil
      ? self.kind(of: node, "PARAM", value: nil) : (nil, nil)
    return SignalParam(
      name: line.name ?? "", isProcess: false, value: defaultValue, at: node.location,
      written: writtenLine(node))
  }

  mutating func signalField(_ node: Node) -> SignalField? {
    guard let name = Self.name(of: node) else { return nil }
    let (schema, defaultValue) = kind(of: node, "FIELD", value: nil)
    var known: JSONValue?
    if case .value(let value)? = defaultValue { known = value }
    return SignalField(name: name, schema: schema ?? .text, defaultValue: known, at: node.location)
  }

  /// A signal's data's schema: each field in the JSON form, its watcher's own and its
  /// `FIELD`s, a `FIELD` giving a watcher's field its kind; and in `required`, those with
  /// no default (docs/building/planning.md § "Its schema").
  static func dataSchema(own: [(String, Schema)], fields: [SignalField]) -> (
    JSONValue, [String: JSONValue], [String: JSONValue]
  ) {
    var properties: [String: JSONValue] = [:]
    var kinds: [String: JSONValue] = [:]
    var defaults: [String: JSONValue] = [:]
    var required: [String] = []
    for (name, schema) in own {
      properties[name] = schema.json
      kinds[name] = schema.json
    }
    for field in fields {
      var json = field.schema.json.objectValue ?? [:]
      if let value = field.defaultValue {
        json["default"] = value
        defaults[field.name] = value
      }
      properties[field.name] = .object(json)
      kinds[field.name] = field.schema.json
    }
    for field in fields where field.defaultValue == nil { required.append(field.name) }
    // docs/wrapp/types.md § "The JSON form" - a schema is a document of its own, the
    // `$defs` its fields' kinds bring at its root.
    let schema = Schema(json: [
      "type": "object", "properties": .object(properties),
      "required": .array(required.map(JSONValue.string)),
    ]).hoistingDefs()
    return (schema.json, kinds, defaults)
  }

}
