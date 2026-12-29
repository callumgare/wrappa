import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// What a watcher finds, and the events of a code instruction's own.
// - docs/wrapp/variables-and-signals.md § "A trigger's data", § "A code instruction's events"
extension Planning {
  /// An event of the code instruction whose use's `WITH` it's in, written alone.
  mutating func eventWatcher(_ written: WatcherWords, schema: JSONValue) -> PlannedWatcher? {
    if !written.words.isEmpty {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "\(written.watchable) is written alone, with no argument",
          location: written.at))
      return nil
    }
    if let option = written.options.first {
      problems.append(
        Problem(
          check: "unknown-option",
          message: "\(written.watchable) takes no --\(option.name)", location: option.location))
      return nil
    }
    return PlannedWatcher(kind: .event(name: written.watchable, schema: schema), at: written.at)
  }

  /// What's said of a word that names no watchable, nor an event heard there.
  static func notAWatchable(_ name: String, _ watcherScope: WatcherScope) -> String {
    let message =
      "\(name) isn't a watchable: wrappa's own are "
      + (WatcherWords.watchables + ["MANUAL TRIGGER"]).joined(separator: ", ")
      + ", and none is registered by that keyword here (a module's is written through "
      + "its name, <module>::<keyword>)"
    guard !watcherScope.events.isEmpty else { return message }
    return message + ". The events of the instruction whose WITH it's in are "
      + watcherScope.events.keys.sorted().joined(separator: ", ")
  }

  /// The fields a watcher finds, each with its kind: a `MATCHES`'s named groups, text; a
  /// `FILE`'s `path`, text; a `GROWS`'s `size` and a `PROCESS … --end`'s `code`, integers
  /// (docs/wrapp/variables-and-signals.md § "A trigger's data").
  static func ownFields(_ watcher: PlannedWatcher) -> [(String, Schema)] {
    switch watcher.kind {
    case .log(_, let pattern, true): return namedGroups(pattern).map { ($0, Schema.text) }
    case .file: return [("path", .text)]
    case .grows: return [("size", .integer)]
    case .process(_, .end), .exit: return [("code", .integer)]
    case .output(_, let pattern, true): return namedGroups(pattern).map { ($0, Schema.text) }
    case .registered(let registered): return registeredFields(registered)
    case .event(_, let schema):
      return (schema["properties"]?.objectValue ?? [:]).sorted { $0.key < $1.key }
        .map { ($0.key, Schema(json: schema).part($0.value)) }
    default: return []
    }
  }

  /// A regex's named groups, in order: `(?<name>…)`, not a look-behind.
  static func namedGroups(_ pattern: String) -> [String] {
    RegexGroups.names(in: pattern)
  }
}
