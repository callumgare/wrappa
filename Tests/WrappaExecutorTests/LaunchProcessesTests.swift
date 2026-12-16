import Foundation
import Testing
import WrappaTestSupport

@testable import WrappaExecutor

/// A launch's processes are found as best the launcher can: by the responsible pid when
/// it can be trusted, `WRAPPA_LAUNCH`, the session and the parent chain.
///
/// @see docs/app-runtime.md § "The launch's processes"
@Suite struct LaunchProcessesTests {
  let launcher: pid_t = 500

  func facts(
    _ pid: pid_t, parent: pid_t = 1, session: pid_t? = nil, marker: String? = nil
  ) -> ProcessFacts {
    ProcessFacts(pid: pid, parent: parent, session: session ?? pid, marker: marker)
  }

  func processes(responsible: ResponsibleProcess? = nil) -> LaunchProcesses {
    LaunchProcesses(launch: "abc", launcher: launcher, responsible: responsible)
  }

  @Test func theMarkerNamesTheLaunchAndTheStep() {
    #expect(processes().marker(step: 2) == "abc:2")
  }

  @Test func theLaunchsMarkerFindsAProcessOfAnyStep() {
    let table = [
      facts(601, marker: "abc:1"), facts(602, marker: "abc:3"), facts(603, marker: "other:1"),
      facts(604),
    ]
    #expect(processes().members(step: nil, roots: [], in: table) == [601, 602])
  }

  @Test func aStepsMarkerFindsOnlyThatStepsProcesses() {
    let table = [facts(601, marker: "abc:1"), facts(602, marker: "abc:2")]
    #expect(processes().members(step: 2, roots: [], in: table) == [602])
  }

  /// A program the launch starts is in a session of its own, which its ordinary children
  /// stay in, whatever they do to their environment.
  @Test func aRootsSessionAndItsDescendantsAreFound() {
    let table = [
      facts(700, parent: launcher), facts(701, parent: 700, session: 700),
      facts(702, parent: 701, session: 702), facts(703, parent: 1, session: 703),
    ]
    #expect(processes().members(step: 1, roots: [700], in: table) == [700, 701, 702])
  }

  /// One reparented to launchd, out of the session and with its environment cleared, is
  /// missed: best effort, as the spec says.
  @Test func aFullyDetachedProcessIsMissed() {
    let table = [facts(703, parent: 1, session: 703)]
    #expect(processes().members(step: nil, roots: [700], in: table).isEmpty)
  }

  @Test func theLauncherIsNeverOneOfThem() {
    let table = [facts(launcher, parent: 1, marker: "abc:1")]
    #expect(processes().members(step: nil, roots: [], in: table).isEmpty)
  }

  /// Only what the launch started is its, not every child of the launcher: run in a
  /// test, the launcher is the test runner, whose other children are other tests'.
  @Test func theLaunchersOtherChildrenArentTheLaunchs() {
    let table = [facts(800, parent: launcher), facts(801, parent: 800, session: 801)]
    #expect(processes().members(step: nil, roots: [], in: table).isEmpty)
    #expect(processes().members(step: nil, roots: [800], in: table) == [800, 801])
  }

  /// A root that has exited and been reaped may have its pid reused: only its session
  /// still finds what it left.
  @Test func anExitedRootsPidIsntMatchedButItsSessionIs() {
    let table = [
      facts(701, parent: 700, session: 701), facts(702, parent: 1, session: 900),
      facts(703, parent: 1, session: 700),
    ]
    #expect(processes().members(step: nil, roots: [700], exited: [700], in: table) == [703])
    let unrelated = [facts(700, parent: 1, session: 650), facts(701, parent: 700, session: 650)]
    #expect(processes().members(step: nil, roots: [700], exited: [700], in: unrelated).isEmpty)
    // The pid reused by a new session's leader: that session is another's.
    let leader = [facts(700, parent: 1, session: 700), facts(701, parent: 700, session: 700)]
    #expect(processes().members(step: nil, roots: [700], exited: [700], in: leader).isEmpty)
  }

  /// A child of this process (the test runner, in a test) that the launch didn't start
  /// is never one of its processes, so a quit can't end another test's.
  @Test(.timeLimit(.minutes(1)))
  func aSiblingChildOfTheTestProcessIsntAMember() async throws {
    let sibling = try SpawnedProcess.spawn(
      "/bin/sleep", arguments: ["30"], environment: ["PATH": "/usr/bin:/bin"],
      workingDirectory: FileManager.default.temporaryDirectory, output: STDERR_FILENO)
    defer { sibling.signalGroup(SIGKILL) }
    let launch = LaunchProcesses(launch: UUID().uuidString, responsible: nil)
    #expect(!launch.members().contains(sibling.pid))
    #expect(!launch.members(step: 1).contains(sibling.pid))
    sibling.signalGroup(SIGKILL)
    _ = await sibling.exit()
  }

  @Test func theEnvironmentIsReadAsTheKernelLaysItOut() {
    // argc, the executable, padding, the arguments, then the environment.
    var bytes: [UInt8] = [2, 0, 0, 0]
    bytes += Array("/bin/tool".utf8) + [0, 0, 0]
    bytes += Array("tool".utf8) + [0] + Array("WRAPPA_LAUNCH=x".utf8) + [0]
    bytes += Array("A=1".utf8) + [0] + Array("WRAPPA_LAUNCH=abc:1".utf8) + [0, 0]
    #expect(
      ProcessTableScan.Arguments.variable("WRAPPA_LAUNCH", in: bytes[...]) == "abc:1")
    #expect(ProcessTableScan.Arguments.variable("B", in: bytes[...]) == nil)
  }

  /// A daemon that left its session and closed its files, its environment kept, is
  /// found by its marker.
  @Test(.timeLimit(.minutes(1)))
  func aDaemonKeepingItsEnvironmentIsFoundByItsMarker() async throws {
    let tag = "launch-processes-\(UUID().uuidString)"
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-launch-processes-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      _ = try? killTagged(tag)
      try? FileManager.default.removeItem(at: folder)
    }
    let ready = folder.appending(path: "ready")
    let launch = LaunchProcesses(launch: UUID().uuidString, responsible: nil)
    let program = try SpawnedProcess.spawn(
      try testHelper().path(percentEncoded: false),
      arguments: [
        "--tag=\(tag)", "--ready=\(ready.path(percentEncoded: false))", "daemonize", "sleep",
        "60s",
      ],
      environment: [LaunchProcesses.variable: launch.marker(step: 1), "PATH": "/usr/bin:/bin"],
      workingDirectory: folder, output: STDERR_FILENO)
    #expect(await program.exit() == 0)
    let deadline = Date().addingTimeInterval(10)
    while !FileManager.default.fileExists(atPath: ready.path(percentEncoded: false)),
      Date() < deadline
    {
      try await Task.sleep(for: .milliseconds(20))
    }
    // The middle fork may not be gone yet as the daemon gets ready: what's found settles
    // on the daemon alone.
    var found = launch.members(step: 1)
    while found.count > 1, Date() < deadline {
      try await Task.sleep(for: .milliseconds(20))
      found = launch.members(step: 1)
    }
    #expect(found.count == 1)
    #expect(launch.members(step: 2).isEmpty)
    LaunchProcesses.signal(found, SIGKILL)
  }
}

/// The launch's processes found among real ones, started through the test helper, as a
/// launch run headless finds them: with no responsible pid to trust.
///
/// @see docs/app-runtime.md § "The launch's processes"
@Suite struct LaunchProcessesRealTests {
  /// A program started as the launch starts one, in a session of its own, with the
  /// helper's arguments; `marker` gives it the launch's `WRAPPA_LAUNCH`.
  func start(_ launch: LaunchProcesses, marker: Bool, _ arguments: [String]) throws
    -> SpawnedProcess
  {
    var environment = ["PATH": "/usr/bin:/bin"]
    if marker { environment[LaunchProcesses.variable] = launch.marker(step: 1) }
    return try SpawnedProcess.spawn(
      try testHelper().path(percentEncoded: false), arguments: arguments,
      environment: environment, workingDirectory: FileManager.default.temporaryDirectory,
      output: STDERR_FILENO)
  }

  /// What's found once it settles on `count` processes, or at the deadline.
  func members(
    of launch: LaunchProcesses, roots: [pid_t], settlingOn count: Int
  ) async throws -> [pid_t] {
    let deadline = Date().addingTimeInterval(10)
    var found = launch.members(step: 1, roots: roots)
    while found.count != count, Date() < deadline {
      try await Task.sleep(for: .milliseconds(20))
      found = launch.members(step: 1, roots: roots)
    }
    return found
  }

  /// A program's ordinary child stays in its session.
  @Test(.timeLimit(.minutes(1)))
  func aProgramsChildIsFound() async throws {
    let tag = "launch-child-\(UUID().uuidString)"
    defer { _ = try? killTagged(tag) }
    let launch = LaunchProcesses(launch: UUID().uuidString, responsible: nil)
    let program = try start(launch, marker: false, ["--tag=\(tag)", "child", "sleep", "60s"])
    let found = try await members(of: launch, roots: [program.pid], settlingOn: 2)
    #expect(found.count == 2)
    let child = try #require(found.first { $0 != program.pid })
    #expect(launch.isMember(child, step: 1, roots: [program.pid]))
    program.signalGroup(SIGKILL)
    _ = await program.exit()
  }

  /// One that left the program's session is found by its parent, while that's running.
  @Test(.timeLimit(.minutes(1)))
  func aChildThatLeftTheSessionIsFoundByItsParent() async throws {
    let tag = "launch-session-child-\(UUID().uuidString)"
    defer { _ = try? killTagged(tag) }
    let launch = LaunchProcesses(launch: UUID().uuidString, responsible: nil)
    let program = try start(
      launch, marker: false, ["--tag=\(tag)", "session-child", "sleep", "60s"])
    let found = try await members(of: launch, roots: [program.pid], settlingOn: 2)
    #expect(found.count == 2)
    let child = try #require(found.first { $0 != program.pid })
    #expect(getsid(child) != program.pid)
    #expect(launch.isMember(child, step: 1, roots: [program.pid]))
    _ = try killTagged(tag)
    _ = await program.exit()
  }

  /// A daemon that left its session, closed its files and cleared its environment is
  /// missed, run headless: only the responsible pid, trusted when LaunchServices opened
  /// the app, would find it.
  ///
  /// @see docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes" - a fully detached process may be missed
  @Test(.timeLimit(.minutes(1)))
  func aDaemonThatClearedItsEnvironmentIsMissedHeadless() async throws {
    let tag = "launch-cleared-\(UUID().uuidString)"
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-launch-cleared-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      _ = try? killTagged(tag)
      try? FileManager.default.removeItem(at: folder)
    }
    let ready = folder.appending(path: "ready")
    let launch = LaunchProcesses(launch: UUID().uuidString, responsible: nil)
    let program = try start(
      launch, marker: true,
      [
        "--tag=\(tag)", "--ready=\(ready.path(percentEncoded: false))", "daemonize",
        "clear-env", "sleep", "60s",
      ])
    #expect(await program.exit() == 0)
    let deadline = Date().addingTimeInterval(10)
    while !FileManager.default.fileExists(atPath: ready.path(percentEncoded: false)),
      Date() < deadline
    {
      try await Task.sleep(for: .milliseconds(20))
    }
    let daemon = try #require(
      try runProgram("/usr/bin/pgrep", ["-f", "--", "--tag=\(tag)"]).output
        .split(separator: "\n").compactMap { pid_t($0) }.first)
    let exited: Set<pid_t> = [program.pid]
    #expect(!launch.members(roots: [program.pid], exited: exited).contains(daemon))
    #expect(!launch.isMember(daemon, roots: [program.pid], exited: exited))
  }
}

/// The responsible pid is private SPI: a missing symbol is skipped with no error, and a
/// match is trusted only when the launcher is responsible for itself.
///
/// @see docs/implementation-notes.md § "The launcher's windows"
@Suite struct ResponsibleProcessTests {
  @Test func aMissingSymbolGivesNothing() {
    #expect(ResponsibleProcess.find(symbol: "wrappa_no_such_responsibility_symbol") == nil)
  }

  @Test func itsTrustedOnlyWhenTheLauncherIsResponsibleForItself() {
    let own = ResponsibleProcess { _ in 500 }
    #expect(own.isTrusted(for: 500))
    let terminals = ResponsibleProcess { _ in 42 }
    #expect(!terminals.isTrusted(for: 500))
    #expect(
      LaunchProcesses(launch: "abc", launcher: 500, responsible: terminals).responsible == nil)
  }

  @Test func whenTrustedItFindsWhatNothingElseWould() {
    let launch = LaunchProcesses(
      launch: "abc", launcher: 500, responsible: ResponsibleProcess { _ in 500 })
    // Its executable given: one left out is read from the Mac's own process 900, which
    // may be a system helper, never the launch's.
    let detached = ProcessFacts(
      pid: 900, parent: 1, session: 900, marker: nil,
      executable: "/Applications/Game.app/Contents/MacOS/game")
    #expect(launch.members(step: nil, roots: [], in: [detached]) == [900])
    // It identifies the launch, not a step.
    #expect(launch.members(step: 1, roots: [], in: [detached]).isEmpty)
  }

  /// AppKit's XPC services (ViewBridge, the open and save panels) are the launcher's
  /// responsibility as soon as it shows a window, as are a program's: they're never the
  /// launch's, or the launch would never end and a quit would signal them (the M4 plan's
  /// M4b).
  @Test func anXPCServiceIsntTheLaunchsByTheResponsiblePid() {
    let launch = LaunchProcesses(
      launch: "abc", launcher: 500, responsible: ResponsibleProcess { _ in 500 })
    let service = ProcessFacts(
      pid: 901, parent: 1, session: 901, marker: nil,
      executable:
        "/System/Library/Frameworks/AppKit.framework/Versions/C/XPCServices/"
        + "ViewBridgeAuxiliary.xpc/Contents/MacOS/ViewBridgeAuxiliary")
    let game = ProcessFacts(
      pid: 902, parent: 1, session: 902, marker: nil,
      executable: "/Users/someone/Applications/Game.app/Contents/Resources/wine/bin/wine")
    // One that has the launch's marker is the launch's, whatever it is.
    let marked = ProcessFacts(
      pid: 903, parent: 1, session: 903, marker: "abc:1",
      executable: "/Applications/Game.app/Contents/XPCServices/Helper.xpc/Contents/MacOS/Helper")
    #expect(launch.members(step: nil, roots: [], in: [service, game, marked]) == [902, 903])
    #expect(LaunchProcesses.isXPCService(service.executable))
    #expect(!LaunchProcesses.isXPCService(game.executable))
    #expect(!LaunchProcesses.isXPCService(nil))
  }

  /// macOS's own helpers are held under their client's responsible pid too:
  /// `diskimages-helper`, for one, under whoever attached a disk image. Found only by the
  /// responsible pid, one whose executable is the system's is never the launch's, or a
  /// launch that attached an image would never end and a quit would signal it.
  ///
  /// @see docs/implementation-notes.md § "The launcher's windows"
  @Test func aSystemHelperIsntTheLaunchsByTheResponsiblePidAlone() {
    let launch = LaunchProcesses(
      launch: "abc", launcher: 500, responsible: ResponsibleProcess { _ in 500 })
    func process(_ pid: pid_t, _ executable: String, marker: String? = nil) -> ProcessFacts {
      ProcessFacts(pid: pid, parent: 1, session: pid, marker: marker, executable: executable)
    }
    let table = [
      process(
        910,
        "/System/Library/PrivateFrameworks/DiskImages2.framework/Versions/A/Resources/"
          + "diskimages-helper"),
      process(911, "/usr/libexec/somehelperd"),
      process(912, "/usr/sbin/somed"),
      // The data volume, as some paths are read, is the person's files, not the system's.
      process(913, "/System/Volumes/Data/Users/someone/Game.app/Contents/MacOS/game"),
      process(914, "/usr/local/bin/tool"),
      process(915, "/Applications/Game.app/Contents/Resources/wine/bin/wineserver"),
      // With the launch's marker, a system helper is the launch's all the same.
      process(916, "/usr/libexec/somehelperd", marker: "abc:1"),
    ]
    #expect(launch.members(step: nil, roots: [], in: table) == [913, 914, 915, 916])
    // A root the launch started itself, or a child of one, is matched by its parents.
    let child = ProcessFacts(
      pid: 917, parent: 920, session: 920, marker: nil, executable: "/usr/sbin/somed")
    let root = ProcessFacts(
      pid: 920, parent: 500, session: 920, marker: nil, executable: "/bin/sh")
    #expect(launch.members(step: nil, roots: [920], in: [child, root]) == [917, 920])
  }

  /// Run from a test, this process isn't responsible for itself (the terminal, or the
  /// test runner, is), so the real lookup is never trusted here.
  @Test func runFromATestTheRealOneIsntTrusted() {
    guard let real = ResponsibleProcess.find() else { return }
    let launch = LaunchProcesses(launch: "abc", responsible: real)
    #expect(launch.responsible == nil || real.isTrusted(for: getpid()))
  }
}

/// A step's `--timeout` ends only a command still running: one that has exited isn't
/// signalled, nor counted as timed out.
/// @see docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"
@Suite struct SignalIfRunningTests {
  @Test(.timeLimit(.minutes(1)))
  func onlyARunningProgramIsSignalled() async throws {
    let running = try SpawnedProcess.spawn(
      "/bin/sleep", arguments: ["30"], environment: ["PATH": "/usr/bin:/bin"],
      workingDirectory: FileManager.default.temporaryDirectory, output: STDERR_FILENO)
    defer { running.signalGroup(SIGKILL) }
    #expect(running.signalGroupIfRunning(SIGTERM))
    #expect(await running.exit() == 128 + SIGTERM)
    #expect(!running.signalGroupIfRunning(SIGTERM))
  }
}
