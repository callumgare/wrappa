import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

// A build's watchers worked out where they're armed, the moments they find, and the `ON`s
// hearing them (docs/wrappfile/states-and-signals.md § "Signals").
extension SignalBus {
  func makeProbe(
    _ watcher: PlannedWatcher, key: String, contents: URL, params: [String: MonitoredProcess]
  ) throws -> any WatcherProbe {
    func path(_ tagged: JSONValue) throws -> (URL, String) {
      let value = try ReachedValues.evaluate(tagged, at: watcher.at) { name in
        self.resolve(name, params: params, states: [:], data: nil)
      }
      guard let text = value.stringValue else {
        throw Problem(check: "wrong-kind", message: "a path is text, not \(value)", location: nil)
      }
      let url =
        text.hasPrefix("/")
        ? URL(fileURLWithPath: text) : contents.appending(path: text)
      return (url, text)
    }
    switch watcher.kind {
    case .log(let file, let pattern, let isRegex):
      return LogProbe(
        file: try path(file).0, match: isRegex ? .regex(pattern) : .contains(pattern),
        groups: isRegex ? Self.namedGroups(pattern) : [])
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

  /// A regex's named groups, in the order written.
  static func namedGroups(_ pattern: String) -> [String] {
    guard let finder = try? NSRegularExpression(pattern: #"\(\?<([A-Za-z][A-Za-z0-9]*)>"#) else {
      return []
    }
    return finder.matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern))
      .compactMap { Range($0.range(at: 1), in: pattern).map { String(pattern[$0]) } }
  }

  /// A moment a watcher found: its data, each field of its kind
  /// (docs/wrappfile/states-and-signals.md § "A trigger's data" - a regex group is text,
  /// converted to a number by its `FIELD`).
  func moment(_ key: String, _ found: Found) {
    let signal = signals[key]
    var data: [String: JSONValue] = signal?.fieldDefaults ?? [:]
    for (field, value) in found {
      switch value {
      case .integer(let number):
        data[field] = .number(Double(number))
      case .text(let text):
        let kind = signal?.fieldKinds[field]?["type"]?.stringValue
        if kind == "number" || kind == "integer" {
          guard let number = Double(text.trimmingCharacters(in: .whitespaces)),
            kind == "number" || number.rounded() == number
          else {
            warn(
              "\(signal?.name ?? "a signal")'s \(field) is \(kind == "integer" ? "an integer" : "a number"), "
                + "and the line found \(text) for it, so it didn't trigger")
            return
          }
          data[field] = .number(number)
        } else if kind == "boolean" {
          data[field] = .bool(text == "true")
        } else {
          data[field] = .string(text)
        }
      }
    }
    queue.append((key, .object(data)))
  }

  // MARK: `ON`s

  /// An `ON` hearing a moment: its `--when`, then its body's `IF`s decided and its
  /// `TRIGGER`s queued (docs/wrappfile/states-and-signals.md § "Where `ON` can be written").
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
      warn("the ON at \(listener.at.file):\(listener.at.line) couldn't run: \(error.message)")
    }
  }

  func run(
    _ nodes: [ListenerNode], at location: SourceLocation, resolve: (String) -> JSONValue?
  ) throws(Problem) {
    for node in nodes {
      switch node {
      case .trigger(let key, _, let fields, let at):
        var data: [String: JSONValue] = [:]
        for (field, tagged) in fields {
          data[field] = try ReachedValues.evaluate(tagged, at: at, resolve: resolve)
        }
        queue.append((key, .object(data)))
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
