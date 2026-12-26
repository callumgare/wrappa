import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax
import WrappaValues

// A build's watchers worked out where they're armed, the moments they find, and the `ON`s
// hearing them (docs/wrapp/states-and-signals.md § "Signals").
extension SignalBus {
  func makeProbe(
    _ watcher: PlannedWatcher, key: String, contents: URL?, params: [String: MonitoredProcess],
    step: Int? = nil
  ) throws(Problem) -> any WatcherProbe {
    func path(_ tagged: JSONValue) throws(Problem) -> (URL, String) {
      let value = try ReachedValues.evaluate(tagged, at: watcher.at) { name in
        self.resolve(name, params: params, states: [:], data: nil)
      }
      guard let text = value.stringValue else {
        throw Problem(check: "wrong-kind", message: "a path is text, not \(value)", location: nil)
      }
      // docs/wrapp/paths.md § "Where a path can have a scheme" - a watcher's path known
      // only when reached isn't resolved through a scheme, nor read as a relative path.
      if let range = text.range(of: "://"),
        case let scheme = text[..<range.lowerBound], !scheme.isEmpty,
        scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-+.".contains($0)) })
      {
        throw Problem(
          check: "wrong-kind",
          message: "\(text) is a path with a scheme (\(scheme)://), which a watcher's path known "
            + "only when reached isn't resolved through: write it where it's known when planned",
          location: watcher.at)
      }
      if text.hasPrefix("/") { return (URL(fileURLWithPath: text), text) }
      guard let contents else {
        throw Problem(
          check: "top-level-watcher-reads-tree",
          message: "\(text) is in the app, and the top level has no tree with a target",
          location: watcher.at)
      }
      return (contents.appending(path: text), text)
    }
    switch watcher.kind {
    case .log(let file, let pattern, let isRegex):
      let (url, written) = try path(file)
      // docs/wrapp/states-and-signals.md § "Watching a process" - a signal armed with
      // a process as it starts reads all it writes, its first lines included.
      let ownOutput = params.values.contains { $0.isOwnOutput(written) }
      return LogProbe(
        file: url, match: isRegex ? .regex(pattern) : .contains(pattern),
        groups: isRegex ? RegexGroups.names(in: pattern) : [], fromStart: ownOutput)
    case .file(let file):
      let (url, written) = try path(file)
      return FileProbe(file: url, written: written)
    case .grows(let folder):
      return SizeProbe(folder: try path(folder).0)
    case .stalled(let folder, let seconds):
      return SizeProbe(folder: try path(folder).0, stalledFor: seconds)
    case .process(let target, let event):
      let probeEvent = ProcessProbe.Event(rawValue: event.rawValue) ?? .end
      switch target {
      case .named(let name):
        return ProcessProbe(target: .named(name), event: probeEvent)
      case .handle(let read):
        let parts = read.split(separator: ".", maxSplits: 1).map(String.init)
        let process =
          parts.count == 2 ? (parts[0] == "param" ? params[parts[1]] : processes[parts[1]]) : nil
        guard let process else {
          throw Problem(check: "not-alive", message: "\(read) isn't a process here", location: nil)
        }
        return ProcessProbe(target: .started(process), event: probeEvent)
      }
    case .quiet, .event:
      throw Problem(
        check: "wrong-kind", message: "nothing's watched for this event", location: watcher.at)
    case .output(let which, let pattern, let isRegex):
      return LogProbe(
        outputOf: try own(params, at: watcher.at),
        match: isRegex ? .regex(pattern) : .contains(pattern),
        groups: isRegex ? RegexGroups.names(in: pattern) : [],
        stream: OutputStream(rawValue: which.rawValue))
    case .exit:
      return ExitProbe(process: try own(params, at: watcher.at))
    case .window:
      return ProcessProbe(target: .started(try own(params, at: watcher.at)), event: .window)
    case .registered(let registered):
      return try watchProbe(registered, at: watcher.at, params: params, step: step)
    }
  }

  /// The process of the statement whose `WITH` a watcher is in.
  private func own(_ params: [String: MonitoredProcess], at location: SourceLocation)
    throws(Problem) -> MonitoredProcess
  {
    guard let process = params[""] else {
      throw Problem(
        check: "not-alive", message: "there's no process here to watch", location: location)
    }
    return process
  }

  /// A moment a watcher found: its data, each field of its kind, checked against the
  /// signal's schema, as a `TRIGGER`'s is when planned. Data that doesn't fit fails the
  /// build, naming the watcher's line.
  /// See docs/wrapp/instructions/signal.md § "SIGNAL" - a regex group is
  /// text, converted by its `FIELD`, or an error naming the line when it isn't one.
  func moment(_ key: String, _ found: Found, at place: WatcherPlace) {
    let cause = watcherCause(place)
    guard let signal = signals[key] else {
      // An `ON`'s watcher written in place: its data as found, a regex group text.
      enqueueMoment(key, found.data, cause: cause)
      return
    }
    switch SignalWatchers<ArmOwner, WatcherPlace>.data(
      found, kinds: signal.fieldKinds, defaults: signal.fieldDefaults, schema: signal.schema)
    {
    case .success(let data): enqueueMoment(key, data, cause: cause)
    case .failure(let mismatch): wrongData(signal, at: place.at, mismatch.message)
    }
  }

  private func wrongData(_ signal: PlannedSignal, at location: SourceLocation, _ problem: String) {
    fail(
      SignalFailure(
        message: "the watcher at \(location.file):\(location.line) found data that doesn't fit "
          + "\(signal.name)'s fields: \(problem)"))
  }

  /// Why a trigger's data doesn't fit its signal's schema (its fields' kinds, `--one-of`,
  /// the fields with no default), or isn't a value at all (a number that isn't finite).
  static func dataProblem(_ data: JSONValue, of signal: PlannedSignal) -> String? {
    SignalWatchers<ArmOwner, WatcherPlace>.problem(data, schema: signal.schema)
  }

  // MARK: `ON`s

  /// An `ON` hearing a moment: its `--when`, then its body's `IF`s decided and its
  /// `TRIGGER`s queued (docs/wrapp/states-and-signals.md § "Where `ON` can be written").
  /// One that can't run (a value of the wrong kind, a `TRIGGER`'s data that doesn't fit its
  /// signal) fails the build, naming its line, as it would have failed the plan.
  /// What it triggers is caused by it and the `TRIGGER` in its body, in the run of what it
  /// heard (docs/formats/events.md § "Triggers").
  func hear(_ listener: PlannedListener, _ data: JSONValue, cause: TriggerCause?) {
    let states = listener.states.filter { $0.key <= step }.max { $0.key < $1.key }?.value ?? [:]
    let resolve = { (name: String) in self.resolve(name, params: [:], states: states, data: data) }
    do {
      if let when = listener.when {
        guard try holds(when, at: listener.at, resolve: resolve) else { return }
      }
      try run(listener.body, of: listener, heard: cause?.run, resolve: resolve)
    } catch {
      let at = error.location ?? listener.at
      fail(
        SignalFailure(
          message: "the ON at \(listener.at.file):\(listener.at.line) couldn't run: "
            + "\(at.file):\(at.line): \(error.message)"))
    }
  }

  /// A condition worked out: true or false, or the build fails, as a launch would.
  private func holds(
    _ condition: JSONValue, at location: SourceLocation, resolve: (String) -> JSONValue?
  ) throws(Problem) -> Bool {
    let value = try ReachedValues.evaluate(condition, at: location, resolve: resolve)
    guard let holds = value.boolValue else {
      throw Problem(
        check: "wrong-kind",
        message:
          "a condition is true or false, not \(value.kindName.withArticle) \(value.jsonText)",
        location: location)
    }
    return holds
  }

  func run(
    _ nodes: [ListenerNode], of listener: PlannedListener, heard: Int?,
    resolve: (String) -> JSONValue?
  ) throws(Problem) {
    let location = listener.at
    for node in nodes {
      switch node {
      case .trigger(let key, let name, let fields, let at):
        var data: [String: JSONValue] = [:]
        for (field, tagged) in fields {
          data[field] = try ReachedValues.evaluate(tagged, at: at, resolve: resolve)
        }
        // docs/wrapp/instructions/trigger.md § "TRIGGER" - each option of its field's kind.
        if let signal = signals[key], let problem = Self.dataProblem(.object(data), of: signal) {
          throw Problem(check: "wrong-kind", message: "TRIGGER \(name): \(problem)", location: at)
        }
        // docs/wrapp/types.md § "Kinds" - a record's field left out is its default.
        let filled = signals[key].map { Schema(json: $0.schema).filled(.object(data)) }
        var by: [String: JSONValue] = [:]
        by["on"] = statementID(location)
        by["trigger"] = statementID(at)
        let cause = TriggerCause(by: .object(by), run: heard)
        queue.append(
          Queued(key: key, data: filled ?? .object(data), moment: current, cause: cause))
      case .command(let command, let at):
        try give(command, to: listener.step, at: at, resolve: resolve)
      case .statement:
        // docs/formats/plan.md § "The run order" - an ON's body has no runs.
        continue
      case .branches(let branches, _):
        var taken: ListenerBranch?
        for branch in branches {
          guard let condition = branch.condition else {
            taken = branch
            break
          }
          if try holds(condition, at: location, resolve: resolve) {
            taken = branch
            break
          }
        }
        if let taken { try run(taken.body, of: listener, heard: heard, resolve: resolve) }
      }
    }
  }

  /// A read as the build runs: a trigger's data, a state's value where the `ON` hears it,
  /// a process's field, a signal's parameter of kind `process`.
  func resolve(
    _ name: String, params: [String: MonitoredProcess], states: [String: JSONValue],
    data: JSONValue?
  ) -> JSONValue? {
    if let value = states[name] { return value }
    let parts = name.components(separatedBy: ".")
    let namespace = parts[0].components(separatedBy: "::").last ?? parts[0]
    switch namespace {
    case "event":
      guard let data else { return nil }
      // A field of a record a field holds is read through it (`s.drives`).
      // One an optional group left out is `null`, as in a launch.
      return parts.dropFirst().reduce(data) { $0[$1] ?? .null }
    case "param", "process":
      guard parts.count >= 2 else { return nil }
      let process =
        namespace == "param" ? params[parts[1]] : processes[parts[1]]
      guard let process else { return nil }
      guard parts.count >= 3 else { return process.name.map(JSONValue.string) ?? .null }
      return process.field(parts[2]).map(JSONValue.string)
    default:
      return nil
    }
  }
}
