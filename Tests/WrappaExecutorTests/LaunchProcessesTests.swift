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
    let detached = ProcessFacts(pid: 900, parent: 1, session: 900, marker: nil)
    #expect(launch.members(step: nil, roots: [], in: [detached]) == [900])
    // It identifies the launch, not a step.
    #expect(launch.members(step: 1, roots: [], in: [detached]).isEmpty)
  }

  /// Run from a test, this process isn't responsible for itself (the terminal, or the
  /// test runner, is), so the real lookup is never trusted here.
  @Test func runFromATestTheRealOneIsntTrusted() {
    guard let real = ResponsibleProcess.find() else { return }
    let launch = LaunchProcesses(launch: "abc", responsible: real)
    #expect(launch.responsible == nil || real.isTrusted(for: getpid()))
  }
}
