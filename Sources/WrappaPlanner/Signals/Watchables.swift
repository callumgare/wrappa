import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

/// A watcher as written, before its values are worked out where it's armed: its watchable,
/// the words after it, and its options (docs/wrapp/states-and-signals.md § "Signals").
struct WatcherWords {
  /// The watchable, upper case: `LOG`, `FILE`, `GROWS`, `STALLED`, `QUIET`, `PROCESS`,
  /// `MANUAL`.
  var watchable: String
  var words: [Word]
  var options: [OptionItem]
  var at: SourceLocation

  /// The watcher of a `SIGNAL <name> ON <watcher>` line, or an `ON <watcher>` line (in a
  /// `SIGNAL` block, or written in place): its words, those an `ON`'s own options aside.
  init?(_ items: [Item], at location: SourceLocation, skipping: Int = 0, ownOptions: Set<String>) {
    var words: [Word] = []
    var options: [OptionItem] = []
    for item in items {
      switch item {
      case .word(let word): words.append(word)
      case .option(let option): if !ownOptions.contains(option.name) { options.append(option) }
      }
    }
    words = Array(words.dropFirst(skipping))
    guard let first = words.first else { return nil }
    watchable = (first.literal ?? first.text).uppercased()
    self.words = Array(words.dropFirst())
    self.options = options
    at = first.location
  }

  /// Whether it's `MANUAL TRIGGER`.
  var isManual: Bool { watchable == "MANUAL" }

  /// wrappa's own watchables (docs/wrapp/states-and-signals.md § "Signals").
  static let watchables = ["LOG", "FILE", "GROWS", "STALLED", "QUIET", "PROCESS"]
  /// Those heard only in a `WITH`, of its statement's own process
  /// (docs/wrapp/states-and-signals.md § "Events of a statement's own").
  static let ownWatchables = ["OUTPUT", "EXIT", "WINDOW"]
}

/// What a watcher's arguments are worked out with where it's armed.
struct WatcherScope {
  /// The signal block's parameters of kind `process`, read as handles.
  var processParams: Set<String> = []
  /// Whether it's in a `WITH`, where a statement's own events are heard.
  var isInWith = false
}

// Watchers: their words checked, and their values worked out where they're armed.
// - docs/wrapp/states-and-signals.md § "Signals"
// - docs/wrapp/instructions/signal.md § "SIGNAL"
// - docs/wrapp/states-and-signals.md § "`QUIET`: nothing for a while"
extension Planning {
  /// A watcher's words worked out: nil when they're wrong, which is reported.
  mutating func watcher(_ written: WatcherWords, _ watcherScope: WatcherScope) async
    -> PlannedWatcher?
  {
    func wrong(_ check: String, _ message: String, at location: SourceLocation? = nil)
      -> PlannedWatcher?
    {
      problems.append(Problem(check: check, message: message, location: location ?? written.at))
      return nil
    }
    func words(_ count: Int, _ shape: String) -> Bool {
      guard written.words.count == count else {
        problems.append(
          Problem(
            check: "wrong-argument-count",
            message: "\(written.watchable) is written \(shape)", location: written.at))
        return false
      }
      return true
    }
    let allowed: [String: Set<String>] = [
      "STALLED": ["for"], "QUIET": ["for"], "PROCESS": ["named", "start", "end", "window"],
      "OUTPUT": ["stdout", "stderr"],
    ]
    for option in written.options where !(allowed[written.watchable] ?? []).contains(option.name) {
      return wrong(
        "unknown-option", "\(written.watchable) takes no --\(option.name)", at: option.location)
    }
    switch written.watchable {
    case _ where WatcherWords.ownWatchables.contains(written.watchable):
      return ownWatcher(written, watcherScope)
    case "LOG":
      guard words(3, "LOG <path> MATCHES \"<regex>\", or LOG <path> CONTAINS \"<text>\"") else {
        return nil
      }
      return await logWatcher(written)
    case "FILE", "GROWS", "STALLED":
      guard words(1, "\(written.watchable) <path>") else { return nil }
      guard let path = await watchedPath(written.words[0]) else { return nil }
      switch written.watchable {
      case "FILE": return PlannedWatcher(kind: .file(path: path), at: written.at)
      case "GROWS": return PlannedWatcher(kind: .grows(path: path), at: written.at)
      default:
        guard let seconds = duration(written) else { return nil }
        return PlannedWatcher(kind: .stalled(path: path, seconds: seconds), at: written.at)
      }
    case "QUIET":
      return quietWatcher(written, watcherScope)
    case "PROCESS":
      return processWatcher(written, watcherScope)
    default:
      // docs/extensions/extension-points.md § "REGISTER WATCHABLE" - a registered one's,
      // a module's through its name.
      if let registered = await registeredWatcher(written) { return registered }
      return wrong(
        "unknown-instruction",
        "\(written.watchable) isn't a watchable: wrappa's own are "
          + (WatcherWords.watchables + ["MANUAL TRIGGER"]).joined(separator: ", ")
          + ", and none is registered by that keyword here (a module's is written through "
          + "its name, <module>::<keyword>)")
    }
  }

  /// `LOG <path> MATCHES "<regex>"` or `LOG <path> CONTAINS "<text>"`.
  private mutating func logWatcher(_ written: WatcherWords) async -> PlannedWatcher? {
    guard let path = await watchedPath(written.words[0]),
      let (pattern, isRegex) = linePattern(written.words[1], written.words[2], after: "LOG <path>")
    else { return nil }
    return PlannedWatcher(
      kind: .log(path: path, pattern: pattern, isRegex: isRegex), at: written.at)
  }

  /// What a line is looked for: `MATCHES "<regex>"` or `CONTAINS "<text>"`.
  private mutating func linePattern(_ how: Word, _ looked: Word, after words: String)
    -> (pattern: String, isRegex: Bool)?
  {
    let isRegex = how.literal?.uppercased() == "MATCHES"
    guard isRegex || how.literal?.uppercased() == "CONTAINS" else {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "\(words) is followed by MATCHES \"<regex>\" or CONTAINS \"<text>\"",
          location: how.location))
      return nil
    }
    guard case .value(.string(let pattern)) = value(of: looked) else { return nil }
    if isRegex && (try? NSRegularExpression(pattern: pattern)) == nil {
      problems.append(
        Problem(
          check: "bad-pattern",
          message: "MATCHES \(pattern) isn't a regular expression (ICU's, as "
            + "NSRegularExpression reads one)", location: looked.location))
      return nil
    }
    return (pattern, isRegex)
  }

  /// `OUTPUT`, `EXIT` or `WINDOW`: an event of the process of the statement whose `WITH`
  /// it's in (docs/wrapp/states-and-signals.md § "Events of a statement's own").
  private mutating func ownWatcher(_ written: WatcherWords, _ watcherScope: WatcherScope)
    -> PlannedWatcher?
  {
    guard watcherScope.isInWith else {
      problems.append(
        Problem(
          check: "wrong-context",
          message: "\(written.watchable) is an event of a RUN's or START's own process, heard only "
            + "in the WITH after its command", location: written.at))
      return nil
    }
    let isOutput = written.watchable == "OUTPUT"
    guard written.words.count == (isOutput ? 2 : 0) else {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: isOutput
            ? "OUTPUT is written OUTPUT MATCHES \"<regex>\", or OUTPUT CONTAINS \"<text>\""
            : "\(written.watchable) is written alone: it's of its WITH's own statement",
          location: written.at))
      return nil
    }
    guard isOutput else {
      return PlannedWatcher(kind: written.watchable == "EXIT" ? .exit : .window, at: written.at)
    }
    guard let (pattern, isRegex) = linePattern(written.words[0], written.words[1], after: "OUTPUT")
    else { return nil }
    let named = Set(written.options.map(\.name))
    for option in written.options where option.value != nil {
      problems.append(
        Problem(
          check: "wrong-kind", message: "--\(option.name) takes no value",
          location: option.location))
      return nil
    }
    // Both are all of it, as neither is.
    let stream: PlannedWatcher.OutputOf =
      named == ["stdout"] ? .stdout : named == ["stderr"] ? .stderr : .output
    return PlannedWatcher(
      kind: .output(stream, pattern: pattern, isRegex: isRegex), at: written.at)
  }

  /// `QUIET <signal>… --for=<duration>`: each signal a named one's handle. In a `WITH`, one
  /// naming none is of the `WITH`'s other events, filled in once they're planned.
  private mutating func quietWatcher(_ written: WatcherWords, _ watcherScope: WatcherScope)
    -> PlannedWatcher?
  {
    guard !written.words.isEmpty || watcherScope.isInWith else {
      problems.append(
        Problem(
          check: "wrong-argument-count", message: "QUIET names the signals it listens to",
          location: written.at))
      return nil
    }
    var keys: [String] = []
    for word in written.words {
      guard let name = word.literal else {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "QUIET's signals are handles, written by their names, bare",
            location: word.location))
        return nil
      }
      guard let decl = signalDecl(named: name, at: word.location) else { return nil }
      keys.append(decl.key)
    }
    guard let seconds = duration(written) else { return nil }
    return PlannedWatcher(kind: .quiet(signals: keys, seconds: seconds), at: written.at)
  }

  /// `PROCESS <process> --start|--end|--window`, or `PROCESS --named="<name>" …`.
  private mutating func processWatcher(_ written: WatcherWords, _ watcherScope: WatcherScope)
    -> PlannedWatcher?
  {
    let events = written.options.filter { ["start", "end", "window"].contains($0.name) }
    guard events.count == 1, let event = PlannedWatcher.ProcessEvent(rawValue: events[0].name)
    else {
      problems.append(
        Problem(
          check: events.isEmpty ? "missing-option" : "repeated-option",
          message: "PROCESS watches one thing: --start, --end or --window", location: written.at))
      return nil
    }
    let named = written.options.first { $0.name == "named" }
    switch (named, written.words.count) {
    case (let named?, 0):
      guard case .word(let word)? = named.value, case .value(.string(let name)) = value(of: word)
      else {
        problems.append(
          Problem(
            check: "wrong-kind", message: "--named is a process's exact name, as text",
            location: named.location))
        return nil
      }
      return PlannedWatcher(kind: .process(.named(name), event: event), at: written.at)
    case (nil, 1):
      guard var name = written.words[0].literal else {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "PROCESS's process is a handle, written by its name, bare",
            location: written.words[0].location))
        return nil
      }
      let isParam = watcherScope.processParams.contains(name)
      // A custom instruction's PARAM of kind process is the process it was given.
      if !isParam, scope.handles[name]?.kind == .process,
        let given = planName(name)
      {
        name = given
      }
      let read = isParam ? "param.\(name)" : "process.\(name)"
      let started =
        flow.inLaunch ? flow.launchStarted.contains(name) : processes.started.contains(name)
      if !isParam && !started {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: "no process \(name) is declared here: a process is a PARAM of kind process, "
              + "or started with START … AS", location: written.words[0].location))
        return nil
      }
      return PlannedWatcher(kind: .process(.handle(read), event: event), at: written.at)
    default:
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "PROCESS names one process, or gives --named=\"<name>\"", location: written.at))
      return nil
    }
  }

  /// `--for=<duration>`, which `STALLED` and `QUIET` need.
  private mutating func duration(_ written: WatcherWords) -> Double? {
    guard let option = written.options.first(where: { $0.name == "for" }) else {
      problems.append(
        Problem(
          check: "missing-option",
          message: "\(written.watchable) needs --for=<duration>, as 10m", location: written.at))
      return nil
    }
    guard case .word(let word)? = option.value, case .value(.string(let text)) = value(of: word),
      let seconds = DurationText.seconds(text), seconds > 0
    else {
      problems.append(
        Problem(
          check: "wrong-kind", message: "--for is a duration, written as 30s, 10m or 1h30m",
          location: option.location))
      return nil
    }
    return seconds
  }

  /// A watched path, tagged: one in the app as a plan writes it, from `Contents/`; one
  /// outside it in full, read only when it's allowed, as an `ADD`'s source is
  /// (docs/wrapp/instructions/signal.md § "SIGNAL"); or one known only
  /// where it's armed (a process's output).
  private mutating func watchedPath(_ word: Word) async -> JSONValue? {
    var worked = value(of: word)
    // docs/wrapp/paths.md § "Where a path can have a scheme" - one known when planned
    // resolved through the schemes visible here, as a path in the app or the Mac's; one
    // with a scheme nothing registers fails the plan, never watched as a relative path.
    if case .value(.string(let written)) = worked {
      guard
        let path = await valuePath(written, use: .app, anywhere: true, at: word.location)
      else { return nil }
      worked = .value(.string(path))
    }
    switch worked {
    case .unknown:
      return nil
    case .reached(let expression):
      if scope.inLaunch {
        guard markReachedStore(expression, at: word.location) else { return nil }
      }
      return expression
    case .value(.string(let path)):
      // docs/wrapp/paths.md § "`store://`" - in a launch, a watched file may be in one
      // of its stores, which the launch then reads.
      if scope.inLaunch, let (store, inside) = StorePath.split(path) {
        guard markLaunchStore(store, at: word.location) else { return nil }
        guard StorePath.normalize(inside) != nil else {
          problems.append(
            Problem(
              check: "wrong-kind", message: "\(path) leaves its store's folder",
              location: word.location))
          return nil
        }
        return ["value": .string(path)]
      }
      if path.hasPrefix("/") {
        guard access.allows(URL(fileURLWithPath: path)) else {
          problems.append(
            Problem(
              check: "path-not-allowed",
              message: "\(path) is outside the app, and nothing allows reading it: allow it "
                + "(--allow-path), or give it as an input", location: word.location))
          return nil
        }
        return ["value": .string(path)]
      }
      guard let normalized = try? AppPath.normalize(path) else {
        problems.append(
          Problem(
            check: "wrong-kind", message: "\(path) isn't a path in the app",
            location: word.location))
        return nil
      }
      return ["value": .string(normalized)]
    case .value(let other):
      problems.append(
        Problem(
          check: "wrong-kind", message: "a watched path is text, not \(other.kindName) \(other)",
          location: word.location))
      return nil
    }
  }

  /// The fields a watcher finds, each with its kind: a `MATCHES`'s named groups, text; a
  /// `FILE`'s `path`, text; a `GROWS`'s `size` and a `PROCESS … --end`'s `code`, integers
  /// (docs/wrapp/states-and-signals.md § "A trigger's data").
  static func ownFields(_ watcher: PlannedWatcher) -> [(String, Schema)] {
    switch watcher.kind {
    case .log(_, let pattern, true): return namedGroups(pattern).map { ($0, Schema.text) }
    case .file: return [("path", .text)]
    case .grows: return [("size", .integer)]
    case .process(_, .end), .exit: return [("code", .integer)]
    case .output(_, let pattern, true): return namedGroups(pattern).map { ($0, Schema.text) }
    case .registered(let registered): return registeredFields(registered)
    default: return []
    }
  }

  /// A regex's named groups, in order: `(?<name>…)`, not a look-behind.
  static func namedGroups(_ pattern: String) -> [String] {
    RegexGroups.names(in: pattern)
  }
}
