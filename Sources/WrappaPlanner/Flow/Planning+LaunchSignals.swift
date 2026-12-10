import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A launch's processes, signals, `ON`s and `EDIT`s, planned as nodes the launcher runs:
// - docs/wrappfile/instructions.md § "The block form"
// - docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block"
// - docs/wrappfile/states-and-signals.md § "Where `ON` can be written"
// - docs/building/planning.md § "Its schema"
extension Planning {
  /// A launch's `RUN`, process, signal or `EDIT` node, planned; nil for another keyword.
  mutating func launchProcessOrSignal(_ keyword: Keyword, _ node: BoundNode) async
    -> [PlannedStep]?
  {
    switch keyword.name {
    case "RUN":
      guard launchMountsAllowed(node, keyword.name) else { return [] }
      return [launchStep(node, keyword.name)].compactMap { $0 }
    case "START":
      guard launchMountsAllowed(node, keyword.name) else { return [] }
      return [launchStart(node)].compactMap { $0 }
    case "STOP", "WAIT": return [launchProcessEnd(node, keyword.name)].compactMap { $0 }
    case "SIGNAL": return [launchSignal(node)].compactMap { $0 }
    case "ON SIGNAL", "ON STATE CHANGE", "ON CONDITION", "ON MANUAL TRIGGER", "ON":
      return await [launchOn(node, keyword)].compactMap { $0 }
    case "TRIGGER": return [launchTrigger(node)].compactMap { $0 }
    case "EDIT": return [launchEdit(node)].compactMap { $0 }
    default: return nil
    }
  }

  // MARK: Processes

  /// `START` in a launch: its command as a `RUN`'s is, with its programs, its `AS` name,
  /// and no `alive`, as what's alive is known only as the launch runs
  /// (docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block").
  mutating func launchStart(_ node: BoundNode) -> PlannedStep? {
    guard var step = launchStep(node, "START") else { return nil }
    step.asName = node.syntax.asName?.literal
    if let name = step.asName { flow.launchStarted.insert(name) }
    return step
  }

  /// `STOP` or `WAIT` in a launch: the process it names, which it's given only if it's
  /// alive when reached; a `STOP` of one that isn't does nothing.
  mutating func launchProcessEnd(_ node: BoundNode, _ keyword: String) -> PlannedStep? {
    guard let name = node.syntax.firstPlainWord?.literal else { return nil }
    var step = launchNodeShell(node, keyword)
    step.arguments = [["value": .string(name)]]
    return step
  }

  /// The signals a launch's `RUN` or `START` names by `--monitor-process`, `--ready-when`,
  /// `--fail-when` or `--done-when`, each checked as a build's are: one given a process
  /// takes one, first (docs/wrappfile/states-and-signals.md § "Arming a signal"). False
  /// when one's wrong, which is reported.
  mutating func checkLaunchStepSignals(
    _ keyword: String, _ options: [PlannedStep.Option], at location: SourceLocation
  ) -> Bool {
    var good = true
    for option in options {
      guard let role = StepSignal.Role(rawValue: option.name),
        let name = option.value?["value"]?.stringValue
      else { continue }
      guard let decl = signalDecl(named: name, at: location) else {
        good = false
        continue
      }
      if decl.params.isEmpty && role != .monitor { continue }
      guard processParam(decl) == nil else { continue }
      problems.append(
        Problem(
          check: "not-a-process-signal",
          message: "\(keyword) --\(role.rawValue)=\(name): the flag gives \(decl.name) one "
            + "process, and \(decl.name) "
            + (decl.params.isEmpty
              ? "takes none, being armed already"
              : "asks for "
                + decl.params.map { "\($0.name) (\($0.isProcess ? "a process" : "a value"))" }
                .joined(separator: ", ")
                + ": it fits a signal whose first parameter is of kind process, and any after "
                + "it have defaults"),
          location: location))
      good = false
    }
    return good
  }

  // MARK: Signals

  /// `SIGNAL` in a launch: declared as anywhere, but the launch's own, armed afresh when
  /// the launch reaches it, so not among the plan's `signals`; planned as a node the
  /// launcher reads (docs/building/planning.md § "Its schema").
  mutating func launchSignal(_ node: BoundNode) -> PlannedStep? {
    let id = declID(node.syntax.location)
    planSignal(node)
    let key = Self.signalKey(id)
    guard let decl = signals.decls[key] else { return nil }
    flow.launchSignalKeys.insert(key)
    return launchSignalNode(decl)
  }

  /// A signal declared outside the launch that it names: recorded with the launch, in the
  /// order first named (docs/building/planning.md § "Its schema" - a block's `signals`).
  mutating func noteLaunchSignal(_ decl: SignalDecl) {
    guard flow.inLaunch, !flow.launchSignalKeys.contains(decl.key),
      !flow.launchOutside.contains(decl.key)
    else { return }
    flow.launchOutside.append(decl.key)
  }

  /// A signal as a launch's node: `SIGNAL` named by its first argument, with its data's
  /// `schema`, and its `PARAM`s, its `ON` line (its watcher, or `MANUAL TRIGGER`) and its
  /// `FIELD`s in its `body`.
  func launchSignalNode(_ decl: SignalDecl) -> PlannedStep {
    var step = PlannedStep(
      keyword: "SIGNAL", options: [], arguments: [["value": .string(decl.name)]], at: decl.at,
      via: decl.context.expansion.via)
    step.schema = decl.schema
    var body: [PlannedStep] = []
    for param in decl.params {
      var node = PlannedStep(
        keyword: "PARAM", options: [], arguments: [["value": .string(param.name)]],
        at: param.at ?? decl.at, via: step.via)
      if param.isProcess { node.schema = Schema.handle(.process).json }
      node.value = param.value.flatMap { tagged($0) }
      body.append(node)
    }
    var on = PlannedStep(
      keyword: "ON", options: [], arguments: [], at: decl.onAt ?? decl.at, via: step.via)
    if let planned = decl.planned {
      on.launchFields["watcher"] = launchWatcherJSON(planned)
    } else {
      on.launchFields["watcher"] = ["watchable": "MANUAL TRIGGER"]
    }
    body.append(on)
    for field in decl.fields {
      var node = PlannedStep(
        keyword: "FIELD", options: [], arguments: [["value": .string(field.name)]],
        at: field.at ?? decl.at, via: step.via)
      node.schema = field.schema.json
      node.value = field.defaultValue.map { ["value": $0] }
      body.append(node)
    }
    step.body = body
    return step
  }

  /// A watcher as a launch records it: its watchable, its path tagged, what it matches,
  /// its duration, the signals a `QUIET` listens to by their names, the process a
  /// `PROCESS` watches as read (`param.p`, `process.server`) or by `named`.
  func launchWatcherJSON(_ watcher: PlannedWatcher) -> JSONValue {
    func tagged(_ path: JSONValue) -> JSONValue {
      if let fields = path.objectValue, fields.count == 1, fields["value"] != nil { return path }
      return ["expression": path]
    }
    switch watcher.kind {
    case .log(let path, let pattern, let isRegex):
      return [
        "watchable": "LOG", "path": tagged(path),
        (isRegex ? "matches" : "contains"): .string(pattern),
      ]
    case .file(let path): return ["watchable": "FILE", "path": tagged(path)]
    case .grows(let path): return ["watchable": "GROWS", "path": tagged(path)]
    case .stalled(let path, let seconds):
      return ["watchable": "STALLED", "path": tagged(path), "for": .number(seconds)]
    case .quiet(let keys, let seconds):
      return [
        "watchable": "QUIET",
        "signals": .array(keys.compactMap { signals.decls[$0]?.name }.map(JSONValue.string)),
        "for": .number(seconds),
      ]
    case .process(let target, let event):
      var json: [String: JSONValue] = ["watchable": "PROCESS", "event": .string(event.rawValue)]
      switch target {
      case .handle(let read): json["process"] = .string(read)
      case .named(let name): json["named"] = .string(name)
      }
      return .object(json)
    }
  }

  /// The signals declared outside the launch that it named, as nodes.
  var launchOutsideSignals: [PlannedStep] {
    flow.launchOutside.compactMap { signals.decls[$0] }.map(launchSignalNode)
  }

  // MARK: ON

  /// What a launch's `ON` listens to, and the signal it hears, if it's one; nil when it's
  /// wrong, which is reported.
  mutating func launchListens(_ node: BoundNode, _ keyword: Keyword) -> (JSONValue, DeclID?)? {
    let syntax = node.syntax
    var listens: JSONValue
    var heard: DeclID?
    switch keyword.name {
    case "ON SIGNAL":
      guard let word = syntax.firstPlainWord, let name = word.literal,
        let decl = signalDecl(named: name, at: word.location)
      else { return nil }
      listens = ["signal": .string(decl.name)]
      heard = decl.id
    case "ON STATE CHANGE":
      guard let word = syntax.firstPlainWord, let name = word.literal else { return nil }
      let parts = name.components(separatedBy: "::")
      guard scope.declaration(Array(parts.dropLast()), "state", parts.last!) != nil else {
        problems.append(
          scope.undeclared(
            Lookup(
              modules: Array(parts.dropLast()), namespace: "state", name: parts.last!, path: []),
            at: word.location))
        return nil
      }
      listens = ["state": .string(scope.readPrefix + name)]
    case "ON CONDITION":
      guard let expression = syntax.expression, let condition = condition(expression) else {
        return nil
      }
      listens = ["condition": condition]
    case "ON MANUAL TRIGGER":
      problems.append(
        Problem(
          check: "wrong-context",
          message: "MANUAL TRIGGER is a SIGNAL block's watcher: an ON listens to a signal, "
            + "a state, a condition or a watcher", location: syntax.location))
      return nil
    default:
      guard
        let written = WatcherWords(
          syntax.items, at: syntax.location, ownOptions: ["when", "latest"])
      else { return nil }
      let allowed = scope.reachedAllowed
      scope.reachedAllowed = true
      let planned = watcher(written, WatcherScope())
      scope.reachedAllowed = allowed
      guard let planned else { return nil }
      // docs/wrappfile/states-and-signals.md § "A trigger's data" - an inline watcher's
      // data can't be read.
      if case .log(_, let pattern, true) = planned.kind, !Self.namedGroups(pattern).isEmpty {
        problems.append(
          Problem(
            check: "unreadable-watcher-data",
            message: "this regex's named groups are data no ON can read, as a watcher written "
              + "in place is unnamed: declare it with SIGNAL, and listen with ON SIGNAL",
            location: syntax.location))
        return nil
      }
      listens = ["watcher": launchWatcherJSON(planned)]
    }
    return (listens, heard)
  }

  /// `ON` in a launch: what it listens to, its `--when` and `--latest`, and its body,
  /// which may hold anything a launch runs but an `ON`, planned as the launch's nodes; it
  /// listens from its line until the launch ends
  /// (docs/wrappfile/states-and-signals.md § "Where `ON` can be written").
  mutating func launchOn(_ node: BoundNode, _ keyword: Keyword) async -> PlannedStep? {
    let syntax = node.syntax
    guard let (listens, heard) = launchListens(node, keyword) else { return nil }
    let saved = scope.heard
    scope.heard = heard.map { ($0, .reached([:])) }
    defer { scope.heard = saved }
    var options: [PlannedStep.Option] = []
    var good = true
    if let option = Self.option("when", of: syntax), case .word(let word)? = option.value {
      if let when = tagged(value(of: word)) {
        options.append(.init(name: "when", value: when))
      } else {
        good = false
      }
    }
    if Self.option("latest", of: syntax) != nil {
      options.append(.init(name: "latest", value: nil))
    }
    let body = await launchBranches([node.body ?? []], complete: false)
    guard good else { return nil }
    var planned = launchNodeShell(node, "ON")
    planned.options = options
    planned.launchFields["listens"] = listens
    planned.body = body.first ?? []
    return planned
  }

  // MARK: TRIGGER

  /// `TRIGGER` in a launch: its signal by its name, and each field of its data as an
  /// option, tagged, defaults filled in, checked against the signal's fields as a build's
  /// is (docs/wrappfile/instructions.md § "TRIGGER").
  mutating func launchTrigger(_ node: BoundNode) -> PlannedStep? {
    let syntax = node.syntax
    guard let word = syntax.firstPlainWord, let name = word.literal,
      let decl = manualSignal(name, at: word.location, line: syntax.location),
      let data = triggerData(syntax, decl)
    else { return nil }
    var options: [PlannedStep.Option] = []
    for field in decl.fields {
      guard let value = data[field.name], let tagged = tagged(value) else { return nil }
      options.append(.init(name: field.name, value: tagged))
    }
    var step = launchNodeShell(node, "TRIGGER")
    step.options = options
    step.arguments = [["value": .string(decl.name)]]
    return step
  }

  // MARK: EDIT

  /// `EDIT` in a launch: its target edited in one of the launch's stores, as the app is
  /// never written to once built. A target known when planned fails the plan unless it's
  /// a `store://` path: one in the app (`launch-writes-app`) or on the Mac
  /// (`launch-edit-outside-stores`); one known when reached is checked as it's reached
  /// (docs/wrappfile/instructions.md § "EDIT").
  mutating func launchEdit(_ node: BoundNode) -> PlannedStep? {
    let syntax = node.syntax
    guard let options = launchOptions(node) else { return nil }
    var arguments: [JSONValue] = []
    for argument in node.arguments {
      guard let value = launchValue(argument.value) else { return nil }
      arguments.append(value)
    }
    let names = Set(options.map(\.name))
    if names.contains("ini") && names.contains("plist") {
      problems.append(
        Problem(
          check: "two-editors",
          message: "EDIT uses one editor: --ini and --plist are two; give each its own EDIT",
          location: syntax.location))
      return nil
    }
    if !names.contains("ini") && !names.contains("plist") {
      problems.append(
        Problem(
          check: "missing-option", message: "EDIT needs an editor's option: --ini or --plist",
          location: syntax.location))
      return nil
    }
    if names.contains("keys-must-exist") && !names.contains("ini") {
      problems.append(
        Problem(
          check: "unknown-option", message: "--keys-must-exist is --ini's, not --plist's",
          location: syntax.location))
      return nil
    }
    guard let target = arguments.first else {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "EDIT needs its target: --\(names.contains("ini") ? "ini" : "plist") has no "
            + "default target", location: syntax.location))
      return nil
    }
    if let reached = target["expression"] {
      guard markReachedStore(reached, at: syntax.location) else { return nil }
    }
    if let known = target["value"]?.stringValue {
      if let (store, path) = StorePath.split(known) {
        guard markLaunchStore(store, at: syntax.location) else { return nil }
        guard StorePath.normalize(path) != nil else {
          problems.append(
            Problem(
              check: "launch-edit-outside-stores",
              message: "EDIT \(known): it leaves its store's folder, and at launch, EDIT edits a "
                + "file in one of the launch's stores", location: syntax.location))
          return nil
        }
      } else if known.hasPrefix("/") {
        problems.append(
          Problem(
            check: "launch-edit-outside-stores",
            message: "EDIT \(known): at launch, EDIT edits a file in one of the launch's stores, "
              + "and a path on the Mac known when the app is built can't be in one: write "
              + "${store.<name>}/… or store://<name>/…", location: syntax.location))
        return nil
      } else {
        problems.append(
          Problem(
            check: "launch-writes-app",
            message: "EDIT \(known): it's in the app, which is never written to once built: at "
              + "launch, EDIT edits a file in one of the launch's stores (${store.<name>}/…), "
              + "seeded from the app's by a step", location: syntax.location))
        return nil
      }
      if names.contains("ini") && names.contains("create") && Edit.isGlob(known) {
        problems.append(
          Problem(
            check: "create-with-glob",
            message: "--create makes one file, and \(known) is a pattern: there's no one file to "
              + "make", location: syntax.location))
        return nil
      }
    }
    var step = launchNodeShell(node, "EDIT")
    step.options = options
    step.arguments = arguments
    return step
  }

  /// A `store://` path in a launch worked out only when reached: the store written at its
  /// start is made the launch's, as one known when planned is. Its store's name never
  /// comes from a value (`store://${…}/…`), which is reported: a store is a handle, known
  /// when planned. One whose whole path is a value (`${state.file}`) names no store the
  /// plan can see, and works only with a store the launch has for another reason
  /// (docs/wrappfile/paths.md § "`store://`").
  mutating func markReachedStore(_ expression: JSONValue, at location: SourceLocation) -> Bool {
    guard let first = expression["text"]?.arrayValue?.first?.stringValue,
      first.hasPrefix("store://")
    else { return true }
    guard let (store, _) = StorePath.split(first), first.dropFirst("store://".count).contains("/")
    else {
      problems.append(
        Problem(
          check: "known-when-reached",
          message: "\(first)…: a store:// path's store is named as written, known when planned, "
            + "never by a value: write store://<name>/… or ${store.<name>}/…",
          location: location))
      return false
    }
    return markLaunchStore(store, at: location)
  }

  /// A store a launch names by a `store://` path: recorded as used, and as the launch's,
  /// so it's made, checked and locked before the first step (docs/wrappfile/paths.md
  /// § "`store://`"). False when it isn't declared, which was reported.
  mutating func markLaunchStore(_ written: String, at location: SourceLocation) -> Bool {
    guard let (store, _) = resolveStore(written, at: location) else { return false }
    if let folder = store.folder, store.lockKnown {
      stores.used[folder, default: []].insert(scope.readPrefix + written)
      stores.readByLaunch.insert(folder)
    }
    return true
  }
}
