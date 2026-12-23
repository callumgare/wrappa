import Darwin
import Foundation

/// Shutting Wine down, more forcefully at each stage, and clearing what a killed session
/// left.
///
/// docs/modules/wine/running-programs.md § "Sharing a Wine server" - Shutting Wine down
public struct WineServer: Sendable {
  /// How long each stage is waited for, before stretching on a loaded Mac.
  public struct Periods: Sendable, Equatable {
    /// For Wine's programs to end by themselves, or leave only system programs.
    public var grace: TimeInterval
    /// For the server to end after `wineserver -k`, and again after `-k9`.
    public var stop: TimeInterval
    /// How often the process list is read.
    public var poll: TimeInterval

    /// The periods, in seconds.
    public init(grace: TimeInterval = 5, stop: TimeInterval = 5, poll: TimeInterval = 0.1) {
      self.grace = grace
      self.stop = stop
      self.poll = poll
    }
  }

  /// What shutting down came to.
  public struct Report: Sendable, Equatable {
    /// How the server ended: by itself in the grace period, at `-k`, at `-k9`, or not
    /// seen to end at all.
    public enum Ending: String, Sendable {
      case byItself = "by-itself", killed, killed9, notSeen = "not-seen"
    }

    /// How the server ended.
    public var ending: Ending
    /// The processes killed with `SIGKILL`, by Windows name.
    public var killed: [String]
    /// Whether the waits were stretched, the Mac being heavily loaded.
    public var stretched: Bool
  }

  /// The Wine shut down, and its prefix.
  public var installation: WineInstallation
  /// What runs `wineserver -w`, `-k` and `-k9`.
  public var runner: any WineProgramRunner
  /// The environment Wine's programs get (`WineEnvironment.make`), which names the
  /// prefix.
  public var environment: [String: String]
  /// Programs that outlive the one that matters and never end by themselves (Steam's
  /// overlay), by Windows name: a session with only these and system programs left is
  /// done.
  public var leftovers: Set<String>
  /// How long each stage is waited for.
  public var periods: Periods
  /// Whether the Mac is heavily loaded now; each wait is three times as long when it is.
  public var isHeavilyLoaded: @Sendable () -> Bool
  /// Where Wine's processes are found: its programs run from the version's files, in
  /// the prefix.
  public var processes: WineProcesses

  /// Shutting down an installation's Wine, its processes found in its prefix.
  public init(
    installation: WineInstallation, runner: any WineProgramRunner,
    environment: [String: String], leftovers: Set<String> = [], periods: Periods = Periods(),
    isHeavilyLoaded: @escaping @Sendable () -> Bool = WineServer.macIsHeavilyLoaded
  ) {
    self.installation = installation
    self.runner = runner
    self.environment = environment
    self.leftovers = leftovers
    self.periods = periods
    self.isHeavilyLoaded = isHeavilyLoaded
    self.processes = WineProcesses(installation)
  }

  /// A heavily loaded Mac: its one-minute load average at or above its number of
  /// active cores.
  @Sendable public static func macIsHeavilyLoaded() -> Bool {
    var loads = [Double](repeating: 0, count: 1)
    guard getloadavg(&loads, 1) == 1 else { return false }
    return loads[0] >= Double(ProcessInfo.processInfo.activeProcessorCount)
  }

  /// Shuts Wine down: a grace period ending when the server ends or only system
  /// programs and leftovers are left, then `wineserver -k`, then `-k9` with every one of
  /// Wine's processes in the prefix killed; however it ends, any still there are killed
  /// last. `fromKill` begins at `wineserver -k`, with no grace period, as a started
  /// server's stop does, its programs being the session's
  /// (docs/modules/wine/running-programs.md § "Sharing a Wine server" - its stop begins at wineserver -k).
  public func shutDown(fromKill: Bool = false) async throws -> Report {
    let factor: Double = isHeavilyLoaded() ? 3 : 1
    var killed: [pid_t: String] = [:]
    defer {
      // Wine's processes still in the prefix are killed last, as a server that has gone
      // can leave programs that never notice.
      WineProcesses.kill(processes.list())
    }
    let ending: Report.Ending
    if !fromKill, try await waitForServerOrIdle(for: periods.grace * factor) == .serverEnded {
      ending = .byItself
    } else {
      _ = try await wineserver(["-k"], timeout: periods.stop * factor)
      if try await waitForServer(for: periods.stop * factor) {
        ending = .killed
      } else {
        _ = try await wineserver(["-k9"], timeout: periods.stop * factor)
        let left = processes.list()
        for process in left { killed[process.pid] = process.name }
        WineProcesses.kill(left)
        ending = try await waitForServer(for: periods.stop * factor) ? .killed9 : .notSeen
      }
    }
    for process in processes.list() { killed[process.pid] = process.name }
    return Report(ending: ending, killed: killed.values.sorted(), stretched: factor > 1)
  }

  /// Before a session opens: programs left in the prefix by a session that was killed
  /// are killed, when no server is running, so nothing takes one of them for its own.
  /// Their Windows names.
  @discardableResult
  public func clearLeftovers() async throws -> [String] {
    guard try await !isRunning() else { return [] }
    let left = processes.list()
    WineProcesses.kill(left)
    return left.map(\.name)
  }

  /// At launch, what a killed session left on the old mount: its server, told
  /// `wineserver -k`, then the programs of its Wine left running.
  @discardableResult
  public func clearKilledSession() async throws -> [String] {
    if try await isRunning() {
      _ = try await wineserver(["-k"], timeout: periods.stop)
      _ = try await waitForServer(for: periods.stop)
    }
    let left = processes.list()
    WineProcesses.kill(left)
    return left.map(\.name)
  }

  /// Beside a started server, a `RUN`'s wait for its programs: done once only system
  /// programs are left. Whether that came before the deadline.
  public func waitForPrograms(until deadline: Date = .distantFuture) async -> Bool {
    while Date() < deadline, !Task.isCancelled {
      if WineProcesses.onlySystemPrograms(processes.list()) { return true }
      try? await Task.sleep(for: .seconds(periods.poll))
    }
    return WineProcesses.onlySystemPrograms(processes.list())
  }

  /// Whether a server is running for the prefix: a `wineserver` process run from this
  /// app's Wine, found in the Mac's process list. Never by asking `wineserver` itself,
  /// which starts a server when it finds none.
  public func isRunning() async throws -> Bool {
    processes.list().contains(where: WineProcesses.isServer)
  }

  enum Waited { case serverEnded, idle, timedOut }

  /// Waits for the first of the server ending (`wineserver -w`) and only system
  /// programs and leftovers being left.
  func waitForServerOrIdle(for period: TimeInterval) async throws -> Waited {
    let waiting = try await runner.start(launch(["-w"]))
    let deadline = Date().addingTimeInterval(period)
    var waited = Waited.timedOut
    while Date() < deadline, !Task.isCancelled {
      if waiting.exitStatus != nil {
        waited = .serverEnded
        break
      }
      if WineProcesses.onlySystemPrograms(processes.list(), leftovers: leftovers) {
        waited = .idle
        break
      }
      try? await Task.sleep(for: .seconds(periods.poll))
    }
    // The server may have ended in the same moment: a routine ending goes straight on
    // to `-k`, which then finds nothing.
    if waiting.exitStatus != nil { waited = .serverEnded }
    await waiting.end()
    return waited
  }

  /// Waits for the server to end (`wineserver -w`), for a while; whether it did.
  func waitForServer(for period: TimeInterval) async throws -> Bool {
    try await runner.run(launch(["-w"]), timeout: period) != nil
  }

  func wineserver(_ arguments: [String], timeout: TimeInterval) async throws -> Int32? {
    try await runner.run(launch(arguments), timeout: timeout)
  }

  func launch(_ arguments: [String]) -> WineProgramLaunch {
    WineProgramLaunch(
      executable: installation.wineserver, arguments: arguments, environment: environment)
  }
}
