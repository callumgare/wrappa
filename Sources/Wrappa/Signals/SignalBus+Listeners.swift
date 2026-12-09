import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

// A build's watchers worked out where they're armed, the moments they find, and the `ON`s
// hearing them (docs/wrappfile/states-and-signals.md § "Signals").
extension SignalBus {
  func makeProbe(
    _ watcher: PlannedWatcher, key: String, contents: URL?, params: [String: MonitoredProcess]
  ) throws(Problem) -> any WatcherProbe {
    func path(_ tagged: JSONValue) throws(Problem) -> (URL, String) {
      let value = try ReachedValues.evaluate(tagged, at: watcher.at) { name in
        self.resolve(name, params: params, states: [:], data: nil)
      }
      guard let text = value.stringValue else {
        throw Problem(check: "wrong-kind", message: "a path is text, not \(value)", location: nil)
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
      // docs/wrappfile/states-and-signals.md § "Watching a process" - a signal armed with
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
    case .quiet:
      throw Problem(check: "wrong-kind", message: "QUIET watches no file", location: nil)
    }
  }

  /// A moment a watcher found: its data, each field of its kind, checked against the
  /// signal's schema, as a `TRIGGER`'s is when planned. Data that doesn't fit fails the
  /// build, naming the watcher's line.
  /// See docs/wrappfile/states-and-signals.md § "Declaring a signal" - a regex group is
  /// text, converted by its `FIELD`, or an error naming the line when it isn't one.
  func moment(_ key: String, _ found: Found, at location: SourceLocation) {
    guard let signal = signals[key] else {
      // An `ON`'s watcher written in place: its data can't be read.
      enqueueMoment(key, [:])
      return
    }
    var data: [String: JSONValue] = signal.fieldDefaults
    for (field, value) in found {
      switch value {
      case .integer(let number):
        data[field] = .number(Double(number))
      case .text(let text):
        let kind = signal.fieldKinds[field]?["type"]?.stringValue
        switch kind {
        case "number", "integer":
          guard let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite
          else {
            return wrongData(
              signal, at: location,
              "\(field) is \(kind == "integer" ? "an integer" : "a number"), and the line found "
                + "\(JSONValue.string(text)) for it")
          }
          data[field] = .number(number)
        case "boolean":
          guard text == "true" || text == "false" else {
            return wrongData(
              signal, at: location,
              "\(field) is true or false, and the line found \(JSONValue.string(text)) for it")
          }
          data[field] = .bool(text == "true")
        default:
          data[field] = .string(text)
        }
      }
    }
    if let problem = Self.dataProblem(.object(data), of: signal) {
      return wrongData(signal, at: location, problem)
    }
    enqueueMoment(key, .object(data))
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
    for (field, value) in (data.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
      if let number = value.numberValue, !number.isFinite {
        return "field \(field): \(number) isn't a number a value can be"
      }
    }
    return Schema(json: signal.schema).problem(with: data)
  }

  // MARK: `ON`s

  /// An `ON` hearing a moment: its `--when`, then its body's `IF`s decided and its
  /// `TRIGGER`s queued (docs/wrappfile/states-and-signals.md § "Where `ON` can be written").
  /// One that can't run (a value of the wrong kind, a `TRIGGER`'s data that doesn't fit its
  /// signal) fails the build, naming its line, as it would have failed the plan.
  func hear(_ listener: PlannedListener, _ data: JSONValue) {
    let states = listener.states.filter { $0.key <= step }.max { $0.key < $1.key }?.value ?? [:]
    let resolve = { (name: String) in self.resolve(name, params: [:], states: states, data: data) }
    do {
      if let when = listener.when {
        guard try ReachedValues.evaluate(when, at: listener.at, resolve: resolve) == .bool(true)
        else { return }
      }
      try run(listener.body, at: listener.at, resolve: resolve)
    } catch {
      let at = error.location ?? listener.at
      fail(
        SignalFailure(
          message: "the ON at \(listener.at.file):\(listener.at.line) couldn't run: "
            + "\(at.file):\(at.line): \(error.message)"))
    }
  }

  func run(
    _ nodes: [ListenerNode], at location: SourceLocation, resolve: (String) -> JSONValue?
  ) throws(Problem) {
    for node in nodes {
      switch node {
      case .trigger(let key, let name, let fields, let at):
        var data: [String: JSONValue] = [:]
        for (field, tagged) in fields {
          data[field] = try ReachedValues.evaluate(tagged, at: at, resolve: resolve)
        }
        // docs/wrappfile/instructions.md § "TRIGGER" - each option of its field's kind.
        if let signal = signals[key], let problem = Self.dataProblem(.object(data), of: signal) {
          throw Problem(check: "wrong-kind", message: "TRIGGER \(name): \(problem)", location: at)
        }
        queue.append(Queued(key: key, data: .object(data), moment: current))
      case .branches(let branches):
        for branch in branches {
          guard let condition = branch.condition else {
            try run(branch.body, at: location, resolve: resolve)
            break
          }
          if try ReachedValues.evaluate(condition, at: location, resolve: resolve) == .bool(true) {
            try run(branch.body, at: location, resolve: resolve)
            break
          }
        }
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
    case "signal":
      guard let data else { return nil }
      return parts.count >= 3 ? data[parts[2]] : data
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
