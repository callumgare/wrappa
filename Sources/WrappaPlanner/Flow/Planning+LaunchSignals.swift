import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A launch's processes, signals, `ON`s and `EDIT`s, planned as nodes the launcher runs:
// - docs/wrapp/instructions/launch.md § "The block form"
// - docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"
// - docs/wrapp/states-and-signals.md § "Where `ON` can be written"
// - docs/formats/plan.md § "A launch's nodes"
extension Planning {
  /// A launch's `RUN`, process, signal or `EDIT` node, planned; nil for another keyword.
  mutating func launchProcessOrSignal(_ keyword: Keyword, _ node: BoundStatement) async
    -> [PlannedStatement]?
  {
    switch keyword.name {
    case "RUN":
      guard launchMountsAllowed(node, keyword.name) else { return [] }
      return [await launchStep(node, keyword.name)].compactMap { $0 }
    case "START":
      guard launchMountsAllowed(node, keyword.name) else { return [] }
      return [await launchStart(node)].compactMap { $0 }
    case "STOP" where node.syntax.firstPlainWord == nil: return [launchNodeShell(node, "STOP")]
    case "FAIL": return [launchFail(node)].compactMap { $0 }
    case "READY": return [launchNodeShell(node, "READY")]
    case "STOP", "WAIT", "UNMOUNT":
      return [launchProcessEnd(node, keyword.name)].compactMap { $0 }
    case "SIGNAL": return [await launchSignal(node)].compactMap { $0 }
    case "ON SIGNAL", "ON STATE CHANGE", "ON CONDITION", "ON MANUAL TRIGGER", "ON":
      return await [launchOn(node, keyword)].compactMap { $0 }
    case "TRIGGER": return [launchTrigger(node)].compactMap { $0 }
    case "EDIT": return await [launchEdit(node)].compactMap { $0 }
    default: return nil
    }
  }

  // MARK: Processes

  /// `START` in a launch: its command as a `RUN`'s is, with its programs, its `AS` name,
  /// and no `alive`, as what's alive is known only as the launch runs
  /// (docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block").
  mutating func launchStart(_ node: BoundStatement) async -> PlannedStatement? {
    guard var step = await launchStep(node, "START") else { return nil }
    step.asName = node.syntax.asName?.literal.flatMap(planName)
    if let name = step.asName { flow.launchStarted.insert(name) }
    return step
  }

  /// `STOP`, `WAIT` or `UNMOUNT` in a launch: the process or mount it names, which it's
  /// given only if it's alive when reached; one that isn't does nothing.
  mutating func launchProcessEnd(_ node: BoundStatement, _ keyword: String) -> PlannedStatement? {
    guard let written = node.syntax.firstPlainWord?.literal, let name = planName(written) else {
      return nil
    }
    var step = launchNodeShell(node, keyword)
    step.arguments = [["value": .string(name)]]
    return step
  }

  /// The signals a launch's `RUN` or `START` names by `--monitor-process`, `--ready-when`,
  /// `--fail-when` or `--done-when`, each checked as a build's are: one given a process
  /// takes one, first (docs/wrapp/states-and-signals.md § "Arming a signal"). False
  /// when one's wrong, which is reported.
  mutating func checkLaunchStepSignals(
    _ keyword: String, _ options: [PlannedStatement.Option], at location: SourceLocation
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
  /// launcher reads (docs/formats/plan.md § "A launch's nodes").
  mutating func launchSignal(_ node: BoundStatement) async -> PlannedStatement? {
    let id = declID(node.syntax.location)
    await planSignal(node)
    let key = Self.signalKey(id)
    guard let decl = signals.decls[key] else { return nil }
    flow.launchSignalKeys.insert(key)
    return launchSignalNode(decl)
  }

  /// A signal declared outside the launch that it names: recorded with the launch, in the
  /// order first named (docs/formats/plan.md § "Its schema" - a block's `signals`).
  mutating func noteLaunchSignal(_ decl: SignalDecl) {
    guard flow.inLaunch, !flow.launchSignalKeys.contains(decl.key),
      !flow.launchOutside.contains(decl.key)
    else { return }
    flow.launchOutside.append(decl.key)
  }

  /// A signal as a launch's node: `SIGNAL` named by its first argument, with its data's
  /// `schema`, and its `PARAM`s, its `ON` line (its watcher, or `MANUAL TRIGGER`) and its
  /// `FIELD`s in its `body`.
  func launchSignalNode(_ decl: SignalDecl) -> PlannedStatement {
    var step = PlannedStatement(
      keyword: "SIGNAL", options: [], arguments: [["value": .string(decl.name)]], at: decl.at,
      via: decl.context.expansion.via)
    step.schema = decl.schema
    var body: [PlannedStatement] = []
    for param in decl.params {
      var node = PlannedStatement(
        keyword: "PARAM", options: [], arguments: [["value": .string(param.name)]],
        at: param.at ?? decl.at, via: step.via)
      if param.isProcess { node.schema = Schema.handle(.process).json }
      node.value = param.value.flatMap { tagged($0) }
      body.append(node)
    }
    var on = PlannedStatement(
      keyword: "ON", options: [], arguments: [], at: decl.onAt ?? decl.at, via: step.via)
    if let planned = decl.planned {
      on.launchFields["watcher"] = launchWatcherJSON(planned)
      if case .registered(let registered) = planned.kind {
        step.launchHandlers = [registered.handler]
      }
    } else {
      on.launchFields["watcher"] = ["watchable": "MANUAL TRIGGER"]
    }
    body.append(on)
    for field in decl.fields {
      var node = PlannedStatement(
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
      // docs/formats/plan.md § "A launch's nodes" - one naming no signals listens to its
      // WITH's other events.
      let names = keys.compactMap { signals.decls[$0]?.name }.map(JSONValue.string)
      return [
        "watchable": "QUIET", "signals": names.isEmpty ? .null : .array(names),
        "for": .number(seconds),
      ]
    case .process(let target, let event):
      var json: [String: JSONValue] = ["watchable": "PROCESS", "event": .string(event.rawValue)]
      switch target {
      case .handle(let read): json["process"] = .string(read)
      case .named(let name): json["named"] = .string(name)
      }
      return .object(json)
    case .output(let stream, let pattern, let isRegex):
      return [
        "watchable": "OUTPUT", "of": .string(stream.rawValue),
        (isRegex ? "matches" : "contains"): .string(pattern),
      ]
    case .exit: return ["watchable": "EXIT"]
    case .window: return ["watchable": "WINDOW"]
    // docs/formats/plan.md § "A launch's nodes" - a registered watchable's, with its
    // program as the app holds it.
    case .registered(let registered):
      return [
        "watchable": .string(registered.written), "name": .string(registered.name),
        "handler": registered.handler.json,
        "arguments": .array(registered.arguments),
        "fields": registered.fields, "context": registered.context,
      ]
    // What an ON listens to, and a step's key: `launchListens` records it as an `event`.
    case .event(let name, _): return ["event": .string(name)]
    }
  }

  /// The signals declared outside the launch that it named, as nodes.
  var launchOutsideSignals: [PlannedStatement] {
    flow.launchOutside.compactMap { signals.decls[$0] }.map(launchSignalNode)
  }

  // MARK: ON

  /// What a launch's `ON` listens to, and the event its body reads; nil when it's wrong,
  /// which is reported.
  mutating func launchListens(
    _ node: BoundStatement, _ keyword: Keyword, _ watcherScope: WatcherScope
  ) async -> (JSONValue, HeardEvent)? {
    let syntax = node.syntax
    var listens: JSONValue
    let heard: HeardEvent
    switch keyword.name {
    case "ON SIGNAL":
      guard let word = syntax.firstPlainWord, let name = word.literal,
        let decl = signalDecl(named: name, at: word.location)
      else { return nil }
      listens = ["signal": .string(decl.name)]
      heard = event(of: decl)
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
      listens = ["state": .string(stateLaunchName(name))]
      heard = .stateChange
    case "ON CONDITION":
      guard let expression = syntax.expression, let condition = condition(expression) else {
        return nil
      }
      listens = ["condition": condition]
      heard = .condition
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
      let planned = await watcher(written, watcherScope)
      scope.reachedAllowed = allowed
      guard let planned else { return nil }
      heard = Self.event(of: planned, named: written.watchable)
      let watcher = launchWatcherJSON(planned)
      listens = ["watcher": watcher]
      switch planned.kind {
      case .registered(let registered): flow.launchListenHandler = registered.handler
      case .event: listens = watcher
      default: break
      }
    }
    return (listens, heard)
  }

  /// `ON` in a launch: what it listens to, its `--when` and `--latest`, and its body,
  /// which may hold anything a launch runs but an `ON`, planned as the launch's nodes; it
  /// listens from its line until the launch ends
  /// (docs/wrapp/states-and-signals.md § "Where `ON` can be written"), or, in a `WITH`,
  /// while its statement's process is alive.
  mutating func launchOn(
    _ node: BoundStatement, _ keyword: Keyword, _ watcherScope: WatcherScope = WatcherScope()
  ) async -> PlannedStatement? {
    let syntax = node.syntax
    flow.launchListenHandler = nil
    guard let (listens, heard) = await launchListens(node, keyword, watcherScope)
    else { return nil }
    let handler = flow.launchListenHandler
    let saved = scope.event
    scope.event = heard
    defer { scope.event = saved }
    var options: [PlannedStatement.Option] = []
    var good = true
    if let option = Self.option("when", of: syntax), case .word(let word)? = option.value {
      if let when = condition(word).flatMap({ tagged($0) }) {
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
    // docs/extensions/executable-handlers.md § "In a launch" - a registered watchable's
    // program is in the app.
    planned.launchHandlers = handler.map { [$0] } ?? []
    planned.body = body.first ?? []
    return planned
  }

  // MARK: TRIGGER

  /// `TRIGGER` in a launch: its signal by its name, and each field of its data as an
  /// option, tagged, defaults filled in, checked against the signal's fields as a build's
  /// is (docs/wrapp/instructions/trigger.md § "TRIGGER").
  mutating func launchTrigger(_ node: BoundStatement) -> PlannedStatement? {
    let syntax = node.syntax
    guard let word = syntax.firstPlainWord, let name = word.literal,
      let decl = manualSignal(name, at: word.location, line: syntax.location),
      let data = triggerData(syntax, decl)
    else { return nil }
    var options: [PlannedStatement.Option] = []
    for field in decl.fields {
      guard let value = data[field.name], let tagged = tagged(value, kind: field.schema) else {
        return nil
      }
      options.append(.init(name: field.name, value: tagged))
    }
    var step = launchNodeShell(node, "TRIGGER")
    step.options = options
    step.arguments = [["value": .string(decl.name)]]
    return step
  }
}
