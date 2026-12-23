import Foundation
import WineKit
import WrappaExtensionKit

/// How long the runner waits for what a program leaves running: its own limit, counted
/// with a second as half while the Mac is heavily loaded, and never past the step's
/// `--timeout` (docs/modules/wine/running-programs.md § "Running programs" - its limit).
struct LeftoverWait: Sendable {
  var limit: TimeInterval
  /// When the step's `--timeout` runs out, if it has one.
  var deadline: Date?
}

// A Wine program run at build, as a `RUN` runs one and as `WINE::PREFIX --create` runs
// `wineboot` (docs/modules/wine/running-programs.md § "Running programs").
extension WineRunner {
  /// The leftover wait for a step: 5 minutes, or a test's (`WRAPPA_TEST_WINE_WAIT`, in
  /// seconds), cut short to what its `--timeout` left it.
  static func leftoverWait(_ step: any StepContext, timeLeft: TimeInterval?) -> LeftoverWait {
    let limit = WineTree.hook("WRAPPA_TEST_WINE_WAIT", step).flatMap(TimeInterval.init)
    return LeftoverWait(
      limit: limit ?? defaultWait, deadline: timeLeft.map { Date().addingTimeInterval($0) })
  }

  /// docs/modules/wine/running-programs.md § "Running programs": the desktop first unless a started server
  /// is alive, the program (once more if it found no display), its leftovers waited for
  /// with a limit, then Wine shut down, or beside a server its new services handed over.
  /// Wine is shut down too when it fails, but never once it's cancelled: then it starts
  /// nothing more. `asProcess` says the program's first run is the step's process;
  /// `named` and `failing` word a failure (`wine wineboot --init`, `the prefix wasn't
  /// made`).
  static func runProgram(
    _ command: WineCommand, _ wine: WineAtBuild, _ step: any StepContext, server: Int?,
    wait: LeftoverWait, desktop: Bool = true, asProcess: Bool = false, named: String? = nil,
    failing: String? = nil, session macDrives: [PrefixRecord.Drive]? = [],
    cleanExit: WineLaunchOptions.CleanExit? = nil
  ) async throws {
    let processes = WineProcesses(wine.installation)
    let output = FileManager.default.temporaryDirectory.appending(
      path: "wrappa-wine-output-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: output) }
    var status: Int32 = 0
    var noDisplayTwice = false
    var shutDown = false
    var programStarted = Date()
    // docs/modules/wine/drives-and-links.md § "The module's own links" - a RUN with no server alive is
    // a session of its own; `wineboot --init`, which makes the prefix, opens none.
    let session =
      server == nil ? macDrives.map { _ in BuildSession(installation: wine.installation) } : nil
    if server == nil { try await wine.server.clearLeftovers() }
    do {
      try await session?.open(macDrives: macDrives ?? [])
      if server == nil && desktop {
        wine.log("starting Wine's desktop: wine wineboot")
        try await wine.run(wine.installation.wineProgram, ["wineboot"])
      }
      let before = Set(processes.list().map(\.pid))
      programStarted = Date()
      let path = command.program.path(percentEncoded: false)
      var started: (@Sendable (Int32) async throws -> Void)?
      if asProcess {
        started = { @Sendable pid in try await step.started(path, pid: pid) }
      }
      status = try await wine.run(
        command.program, command.arguments, output: output, started: started)
      if Self.foundNoDisplay(output) {
        wine.log("the program found no display (\(noDisplay)): running it once more")
        try? FileManager.default.removeItem(at: output)
        status = try await wine.run(command.program, command.arguments, output: output)
        noDisplayTwice = Self.foundNoDisplay(output)
      }
      // Failed, what it left is ended at once rather than waited for.
      let done = noDisplayTwice ? false : await Self.waitForPrograms(processes, wait)
      try Task.checkCancellation()
      // Only this RUN's programs: never one already there, nor a started server's.
      let left = processes.list().filter {
        !WineProcesses.systemPrograms.contains($0.name) && !before.contains($0.pid)
      }
      if !done && !noDisplayTwice && !left.isEmpty {
        wine.log(
          "Wine's programs still running after the step's wait: "
            + left.map(\.name).joined(separator: ", ") + "; ending them")
      }
      if let server {
        WineProcesses.kill(left)
        let handed = processes.list().filter {
          WineProcesses.systemPrograms.contains($0.name) && !before.contains($0.pid)
        }
        if !handed.isEmpty { try await step.belongsTo(handed.map(\.pid), process: server) }
      } else {
        shutDown = true
        try await wine.shutDown()
        try await session?.close()
      }
    } catch {
      if server == nil, !shutDown, !Task.isCancelled { try? await wine.shutDown() }
      if !Task.isCancelled { try? await session?.close() }
      throw error
    }
    let what = named ?? command.program.lastPathComponent
    let why = failing.map { ": \($0)" } ?? ""
    if noDisplayTwice {
      throw step.refuse("\(what): the program found no display (\(noDisplay)), twice\(why)")
    }
    // docs/modules/wine/running-programs.md § "Running programs" - --clean-exit-log: a status other than 0 is
    // a clean quit when the log, written since the program started, says so.
    if status != 0, let cleanExit,
      cleanExit.says(started: programStarted, prefix: wine.installation.prefix)
    {
      wine.log(
        "\(what) exited \(status), and quit cleanly: its log \(cleanExit.log) has a line "
          + "holding \(cleanExit.line)")
      return
    }
    if status != 0 {
      throw step.refuse(
        "\(what) exited \(status)\(why)" + Self.lastLines(output, count: named == nil ? 10 : 20))
    }
  }

  static func foundNoDisplay(_ output: URL) -> Bool {
    guard let data = FileManager.default.contents(atPath: output.path(percentEncoded: false))
    else { return false }
    return String(decoding: data, as: UTF8.self).contains(noDisplay)
  }

  /// Waits until only Wine's system programs are left, counting a second as half while
  /// the Mac is heavily loaded, and never past the step's deadline; whether that came
  /// within the limit. Cancelled, it stops waiting.
  static func waitForPrograms(_ processes: WineProcesses, _ wait: LeftoverWait) async -> Bool {
    var counted: TimeInterval = 0
    let poll: TimeInterval = 0.2
    while counted < wait.limit, !Task.isCancelled {
      if WineProcesses.onlySystemPrograms(processes.list()) { return true }
      if let deadline = wait.deadline, Date() >= deadline { break }
      try? await Task.sleep(for: .seconds(poll))
      counted += WineServer.macIsHeavilyLoaded() ? poll / 2 : poll
    }
    return WineProcesses.onlySystemPrograms(processes.list())
  }
}
