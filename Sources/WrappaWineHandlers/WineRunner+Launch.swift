import Foundation
import WineKit
import WrappaExtensionKit

/// What a program's `--clean-exit-log` and `--clean-exit-line` ask of its end.
struct CleanExit: Sendable {
  /// The log's Windows path, as written.
  var log: String
  var line: String

  /// Whether a program that started then has quit cleanly: its log, resolved against
  /// the prefix, written since and holding the line.
  func says(started: Date, prefix: URL) -> Bool {
    guard let path = try? WineCommand.macPath(of: log, in: prefix),
      let attributes = try? FileManager.default.attributesOfItem(atPath: path),
      let modified = attributes[.modificationDate] as? Date, modified >= started,
      let data = FileManager.default.contents(atPath: path)
    else { return false }
    let text =
      String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    return text.split(whereSeparator: \.isNewline).contains { $0.contains(line) }
  }
}

// The runner's options at launch, and its work there
// (docs/modules/wine.md § "Running programs" - the launch options, exactly).
extension WineRunner {
  /// The runner's options at launch.
  static let ownAtLaunch: Set<String> = [
    "graphics", "window", "display-mode", "mouse", "quit-key", "quit-confirm-key",
    "clean-exit-log", "clean-exit-line", "fullscreen-setting", "clear",
  ]

  /// Those that arm Second Chance's in-process helpers, which the module doesn't have:
  /// read and checked, and the plan warns they do nothing.
  static let helpersOptions: [String] = [
    "window", "mouse", "quit-key", "quit-confirm-key", "fullscreen-setting",
  ]

  /// Every option is `RUN`'s own or the runner's where it's used; a launch's on a build's
  /// `RUN` fails the plan naming it as a launch's, and any on a `START wineserver`.
  static func checkOptions(
    _ options: [CallOption], _ step: any StepContext, isStart: Bool
  ) throws {
    let given = Dictionary(
      options.filter { !runsOwn.contains($0.name) }.map { ($0.name, $0.value?.stringValue ?? "") },
      uniquingKeysWith: { _, last in last })
    if isStart, let name = given.keys.sorted().first {
      throw step.refuse(
        "START wineserver takes none of the runner's options, as it runs no program of the "
          + "game's: --\(name) is given to the RUN of the game")
    }
    let own = step.usedIn == .build ? ownAtBuild : ownAtLaunch
    for name in given.keys.sorted() where !own.contains(name) {
      if step.usedIn == .build, ownAtLaunch.contains(name) {
        throw step.refuse(
          "--\(name) is a launch's option: the wine module's runner takes it on a RUN in a "
            + "LAUNCH block; at build it takes --display-mode")
      }
      throw step.refuse(
        "the wine module's runner takes no --\(name): at build it takes --display-mode, and "
          + "at launch " + ownAtLaunch.sorted().map { "--\($0)" }.joined(separator: ", "))
    }
    if let mode = given["display-mode"] { try checkDisplayMode(mode, step) }
    guard step.usedIn == .launch else { return }
    try checkChoice(given, "graphics", ["direct-draw", "direct-3d"], step)
    try checkChoice(given, "window", ["fullscreen", "windowed"], step)
    try checkChoice(given, "mouse", ["grab-early", "free"], step)
    if given["quit-confirm-key"] != nil, given["quit-key"] == nil {
      throw step.refuse("--quit-confirm-key is given only beside --quit-key, which it confirms")
    }
    if (given["clean-exit-log"] == nil) != (given["clean-exit-line"] == nil) {
      throw step.refuse(
        "--clean-exit-log and --clean-exit-line are given together: the log, and the line in "
          + "it that says the program quit cleanly")
    }
    if let clear = given["clear"] { _ = try clearedPaths(clear, step) }
    // One warning, as a plan keeps one of a check at a line.
    let helpers = helpersOptions.filter { given[$0] != nil }.map { "--\($0)" }
    if step.phase == .plan, let plan = step as? any CorePlanContext, !helpers.isEmpty {
      let named =
        helpers.count == 1
        ? helpers[0] : helpers.dropLast().joined(separator: ", ") + " and " + helpers.last!
      plan.warn(
        "\(named) \(helpers.count == 1 ? "does" : "do") nothing yet: in Second Chance "
          + "\(helpers.count == 1 ? "it arms" : "each arms") one of the launcher's in-process "
          + "helpers, code loaded into the game's own process, which the wine module doesn't "
          + "have")
    }
  }

  static func checkChoice(
    _ given: [String: String], _ name: String, _ choices: [String], _ step: any StepContext
  ) throws {
    guard let value = given[name], !choices.contains(value) else { return }
    throw step.refuse(
      "--\(name)=\(value) isn't one of " + choices.map { "--\(name)=\($0)" }.joined(separator: ", ")
    )
  }

  /// `--clear`'s paths, split at `;`: each a Windows path on `C:`, not `C:\` itself, with
  /// no `.` or `..` part; anything else fails the plan, naming it.
  static func clearedPaths(_ text: String, _ step: any StepContext) throws -> [String] {
    try text.split(separator: ";", omittingEmptySubsequences: true).map { part in
      let path = String(part)
      let segments = path.dropFirst(3).split(whereSeparator: { $0 == "\\" || $0 == "/" })
      let onC = path.count > 3 && path.prefix(3).lowercased() == "c:\\"
      guard onC, !segments.isEmpty, !segments.contains(where: { $0 == "." || $0 == ".." })
      else {
        throw step.refuse(
          "--clear's \(path) isn't a path to clear: each is a Windows path on C: (not C:\\ "
            + "itself), with no . or .. part, the paths split at ;")
      }
      return path
    }
  }

  /// The option's value, if given.
  static func option(_ name: String, _ options: [CallOption]) -> String? {
    options.last { $0.name == name }?.value?.stringValue
  }

  /// docs/modules/wine.md § "At launch" - a Wine `RUN` or `START` at launch: the session
  /// held (opened by the first), `--clear`'s paths removed, the program run, and the
  /// session let go once Wine is shut down after it, or at a started server's stop.
  static func runAtLaunch(
    _ text: String, _ run: CommandUse, _ step: any StepContext, isStart: Bool, asProcess: Bool
  ) async throws {
    let holder = "\(isStart ? "start" : "run") \(UUID().uuidString)"
    let session = try await WineLaunch.hold(holder, step)
    let wine = try await WineAtBuild.atLaunch(step, session: session)
    let server = run.context.json["carried"]?["server"]?.intValue
    do {
      if run.options.contains(where: { $0.name == "display-mode" }) {
        throw step.refuse(
          "--display-mode isn't built yet: the module doesn't carry display_mode.exe, the "
            + "Windows program that sets it, so a step given it can't be run")
      }
      let command = try WineCommand.read(text, in: wine.installation)
      if isStart {
        try await startServer(
          command, wine, step,
          open: {}, close: { try await WineLaunch.release(holder, session, step) },
          launch: LaunchServer(session: session, holder: holder))
        return
      }
      if let clear = option("clear", run.options) {
        for path in try clearedPaths(clear, step) {
          let removed: Bool
          do {
            removed = try WineCommand.clear(path, in: session.place.prefix)
          } catch let error as WineError {
            throw step.refuse(error.message)
          }
          if removed { wine.log("--clear removed \(path)") }
        }
      }
      var cleanExit: CleanExit?
      if let log = option("clean-exit-log", run.options),
        let line = option("clean-exit-line", run.options)
      {
        cleanExit = CleanExit(log: log, line: line)
      }
      try await runProgram(
        command, wine, step, server: server,
        wait: LeftoverWait(limit: .greatestFiniteMagnitude, deadline: nil), asProcess: asProcess,
        session: nil, cleanExit: cleanExit)
    } catch {
      // Cancelled (a quit), the launch's end closes it once its processes are stopped.
      if !Task.isCancelled, !isStart { try? await WineLaunch.release(holder, session, step) }
      throw error
    }
    try await WineLaunch.release(holder, session, step)
  }
}

/// A server started at launch: the session it holds, and the hold.
struct LaunchServer: Sendable {
  let session: WineLaunchSession
  let holder: String
}

extension WineAtBuild {
  /// Wine in the app at launch, in the session's attached image, with the launch's
  /// environment beneath Wine's and `GST_REGISTRY` in the `gstreamer` store; its programs
  /// started through the step, so the launch finds them as the step's.
  static func atLaunch(_ step: any StepContext, session: WineLaunchSession) async throws
    -> WineAtBuild
  {
    let gstreamer = try await step.store(
      WineLaunch.gstreamerStore, write: true, rebuildOnContentsChange: false)
    let environment = WineEnvironment.make(
      for: session.installation, inherited: WineLaunch.inherited(step), gstreamerStore: gstreamer)
    let runner: any WineProgramRunner =
      (step as? any CoreModuleStepContext).map { StepWineRunner(step: $0, rules: "") }
      ?? PlainWineProgramRunner()
    return WineAtBuild(
      step: step, installation: session.installation, environment: environment, runner: runner)
  }
}
