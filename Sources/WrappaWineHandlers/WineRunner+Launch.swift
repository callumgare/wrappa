import Foundation
import WineKit
import WrappaExtensionKit

// The runner's options at launch, and its work there
// (docs/modules/wine/running-programs.md § "Running programs" - the launch options, exactly).
extension WineRunner {
  /// The runner's options at launch, `WineKit`'s launch options.
  static let ownAtLaunch = WineLaunchOptions.names.union(hostOptions)

  /// Every option is `RUN`'s own or the runner's where it's used; a launch's on a build's
  /// `RUN` fails the plan naming it as a launch's, and any on a `RUN --detach wineserver`.
  static func checkOptions(
    _ options: [CallOption], _ step: any StepContext, isDetached: Bool
  ) throws {
    let given = runnersOptions(options)
    if isDetached, let name = given.keys.sorted().first {
      throw step.refuse(
        "RUN --detach wineserver takes none of the runner's options, as it runs no program of the "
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
    guard step.usedIn == .launch else {
      if let mode = given["display-mode"] { try checkDisplayMode(mode, step) }
      return
    }
    if !isDetached { try checkHostOptions(options, step) }
    // One warning, as a plan keeps one of a check at a line.
    let helpers = try launchOptions(options, step).inert.map { "--\($0)" }
    if step.phase == .plan, let plan = step as? any CorePlanContext, !helpers.isEmpty {
      let named =
        helpers.count == 1
        ? helpers[0] : helpers.dropLast().joined(separator: ", ") + " and " + helpers.last!
      plan.warn(
        "\(named) \(helpers.count == 1 ? "does" : "do") nothing yet: "
          + "\(helpers.count == 1 ? "it arms" : "each arms") one of a launcher's in-process "
          + "helpers, code loaded into the game's own process, which the wine module doesn't "
          + "have")
    }
  }

  /// The runner's own options a `RUN` gives, by name, the last of a name winning.
  static func runnersOptions(_ options: [CallOption]) -> [String: String] {
    Dictionary(
      options.filter { !runsOwn.contains($0.name) }.map { ($0.name, $0.value?.stringValue ?? "") },
      uniquingKeysWith: { _, last in last })
  }

  /// The launch options a `RUN` gives, read and checked as `WineKit` reads them.
  static func launchOptions(_ options: [CallOption], _ step: any StepContext) throws
    -> WineLaunchOptions
  {
    do {
      return try WineLaunchOptions(
        options: runnersOptions(options).filter { !hostOptions.contains($0.key) })
    } catch let error as WineError {
      throw step.refuse(error.message)
    }
  }

  /// docs/modules/wine/prefix.md § "At launch" - a Wine `RUN` at launch: the session
  /// held (opened by the first), `--clear`'s paths removed, the program run, and the
  /// session let go once Wine is shut down after it, or at a started server's stop.
  static func runAtLaunch(
    _ text: String, _ run: CommandUse, _ step: any StepContext, isDetached: Bool, asProcess: Bool
  ) async throws {
    let holder = "\(isDetached ? "start" : "run") \(UUID().uuidString)"
    let session = try await WineLaunch.hold(holder, step)
    var (wine, programs) = try await WineAtBuild.atLaunch(step, session: session)
    // docs/modules/wine/running-programs.md § "Sharing a Wine server" - a launch's alive is known only when
    // reached, so the server is found in what's alive as the work is sent, never carried.
    let server = Self.startedServer(run.context.json)
    do {
      let options = isDetached ? WineLaunchOptions() : try launchOptions(run.options, step)
      let command = try WineCommand.read(text, in: wine.installation)
      if isDetached {
        try await startServer(
          command, wine, step,
          open: {}, close: { try await WineLaunch.release(holder, session, step) },
          launch: LaunchServer(session: session, holder: holder))
        return
      }
      // Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - what a program's options do
      // before it starts is WineKit's, as a caller's own launcher has it done.
      let cleared: [String]
      do {
        cleared = try programs.prepare(options)
      } catch let error as WineError {
        throw step.refuse(error.message)
      }
      for path in cleared { wine.log("--clear removed \(path)") }
      // docs/modules/wine/running-programs.md § "A program's windows in the app's own" - a
      // program reaches the launcher's host by its environment, which what it starts keeps.
      let core = step as? any CoreModuleStepContext
      let hosting = try await hostEnvironment(run.options, session: session, step) {
        core?.log($0)
      }
      if !hosting.isEmpty {
        programs.variables.merge(hosting) { _, host in host }
        wine = WineAtBuild(
          step: step, installation: session.installation, environment: programs.environment(),
          runner: wine.runner)
      }
      try await runProgram(
        command, wine, step, server: server,
        wait: LeftoverWait(limit: .greatestFiniteMagnitude, deadline: nil), asProcess: asProcess,
        session: nil, cleanExit: options.cleanExit)
    } catch {
      // Cancelled (a quit), the launch's end closes it once its processes are stopped.
      if !Task.isCancelled, !isDetached { try? await WineLaunch.release(holder, session, step) }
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
  /// environment beneath Wine's and `GST_REGISTRY` in the `gstreamer` store, as `WineKit`'s
  /// `WinePrograms` gives a caller's own launcher; its programs started through the step,
  /// so the launch finds them as the step's.
  static func atLaunch(_ step: any StepContext, session: WineLaunchSession) async throws
    -> (WineAtBuild, WinePrograms)
  {
    let gstreamer = try await step.store(
      WineLaunch.gstreamerStore, write: true, rebuildOnContentsChange: false)
    let runner: any WineProgramRunner =
      (step as? any CoreModuleStepContext).map { StepWineRunner(step: $0, rules: "") }
      ?? PlainWineProgramRunner()
    let programs = WinePrograms(
      session: session, gstreamer: gstreamer, inherited: WineLaunch.inherited(step),
      runner: runner)
    let wine = WineAtBuild(
      step: step, installation: session.installation, environment: programs.environment(),
      runner: runner)
    return (wine, programs)
  }
}
