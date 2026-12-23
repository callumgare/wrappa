import Darwin
import Foundation
import Testing
import WrappaTestSupport

@testable import WineKit

/// @see docs/modules/wine/running-programs.md § "Sharing a Wine server"
@Suite struct ShutdownTests {
  @Test func findsWineProgramsInThePrefixByTheirWindowsName() throws {
    let wine = try FakeWine()
    let game = try wine.startProgram(#"C:\Games\Drift\Drift.exe"#)
    let services = try wine.startProgram(
      #"C:\windows\system32\services.exe"#,
      folder: try wine.root.folder("Test.app/Contents/SharedSupport/wine-prefix/drive_c"))
    let found = WineProcesses(wine.installation).list()
    #expect(Set(found.map(\.pid)) == [game, services])
    #expect(found.first { $0.pid == game }?.name == "drift.exe")
    #expect(found.first { $0.pid == services }?.name == "services.exe")
  }

  /// A program on a drive, through the `app` link or under `/Volumes`, works outside the
  /// prefix: it's Wine's by its executable alone.
  @Test func findsWinesProgramsWhereverTheyWork() throws {
    let wine = try FakeWine()
    let elsewhere = try TemporaryFolder()
    let game = try wine.startProgram("drift.exe", folder: elsewhere.url)
    #expect(WineProcesses(wine.installation).list().map(\.pid) == [game])
  }

  @Test func leavesOutProgramsNotRunFromThisAppsWine() async throws {
    let wine = try FakeWine()
    let helper = wine.bin.appending(path: "wine-program")
    // A program not run from Wine's files, in the prefix.
    let elsewhere = try TemporaryFolder()
    let copy = elsewhere.url.appending(path: "not-wine")
    try FileManager.default.copyItem(at: helper, to: copy)
    try wine.startProgram("stranger.exe", executable: copy)
    // Another app's Wine, and a folder whose name only starts like Wine's.
    for path in [
      "Other.app/Contents/SharedSupport/wine/bin", "Test.app/Contents/SharedSupport/wine2",
    ] {
      let other = try wine.root.folder(path).appending(path: "wine-program")
      try FileManager.default.copyItem(at: helper, to: other)
      try wine.startProgram("other.exe", executable: other)
      try wine.startProgram("wineserver", executable: other)
    }
    #expect(WineProcesses(wine.installation).list().isEmpty)
    #expect(try await !wine.server().isRunning())
  }

  /// A server is found by the process list, never by asking `wineserver`.
  @Test func findsARunningServerByTheProcessList() async throws {
    let wine = try FakeWine()
    #expect(try await !wine.server().isRunning())
    await wine.startServer()
    #expect(try await wine.server().isRunning())
    await wine.stopServer()
    #expect(try await !wine.server().isRunning())
    #expect(wine.calls.isEmpty)
  }

  @Test func tellsSystemProgramsAndLeftoversFromARunningOne() {
    func process(_ name: String) -> WineProcess {
      WineProcess(pid: 1, executable: "", workingFolder: "", name: name)
    }
    let system = ["services.exe", "winedevice.exe", "plugplay.exe", "explorer.exe"].map(process)
    #expect(WineProcesses.onlySystemPrograms(system))
    #expect(WineProcesses.onlySystemPrograms([]))
    #expect(!WineProcesses.onlySystemPrograms(system + [process("game.exe")]))
    #expect(
      WineProcesses.onlySystemPrograms(
        system + [process("steamwebhelper.exe")], leftovers: ["SteamWebHelper.exe"]))
  }

  @Test func aServerThatEndsByItselfIsLeftToEnd() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    let game = try wine.startProgram("game.exe")
    let running = wine.bin.appending(path: "running")
    let server = try #require(wine.serverPID)
    Task {
      try? await Task.sleep(for: .milliseconds(300))
      await FakeWine.stopServer(server, flag: running)
    }
    let report = try await wine.server(
      periods: WineServer.Periods(grace: 10, stop: 1, poll: 0.05)
    ).shutDown()
    #expect(report.ending == .byItself)
    #expect(wine.calls == ["-w"])
    // A program the server's end left behind is killed last.
    #expect(report.killed == ["game.exe"])
    #expect(await wine.waitForEnd(game))
  }

  @Test func onlySystemProgramsLeftGoesStraightOnToKill() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    let services = try wine.startProgram(#"C:\windows\system32\services.exe"#)
    let started = Date()
    let report = try await wine.server(
      periods: WineServer.Periods(grace: 10, stop: 2, poll: 0.05)
    ).shutDown()
    #expect(Date().timeIntervalSince(started) < 5)
    #expect(report.ending == .killed)
    // The grace period's `wineserver -w` may be ended before it has logged its call.
    #expect(wine.calls.filter { $0 != "-w" } == ["-k"])
    // Wine's programs still in the prefix are killed last.
    #expect(report.killed == ["services.exe"])
    #expect(await wine.waitForEnd(services))
  }

  @Test func aNamedLeftoverCountsAsDone() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    let helper = try wine.startProgram("steamwebhelper.exe")
    let report = try await wine.server(
      leftovers: ["steamwebhelper.exe"],
      periods: WineServer.Periods(grace: 10, stop: 2, poll: 0.05)
    ).shutDown()
    #expect(report.ending == .killed)
    #expect(wine.calls.filter { $0 != "-w" } == ["-k"])
    #expect(await wine.waitForEnd(helper))
  }

  @Test func aRunningProgramIsWaitedForThenKilled() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    wine.ignoresK = true
    let game = try wine.startProgram("game.exe")
    let report = try await wine.server().shutDown()
    #expect(report.ending == .killed9)
    #expect(wine.calls.filter { $0 != "-w" } == ["-k", "-k9"])
    #expect(report.killed == ["game.exe"])
    #expect(await wine.waitForEnd(game))
  }

  @Test func aProgramThatEndsInTheGracePeriodIsntKilled() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    let game = try wine.startProgram("game.exe", ["sleep", "0.3s"])
    let report = try await wine.server(
      periods: WineServer.Periods(grace: 5, stop: 1, poll: 0.05)
    ).shutDown()
    #expect(report.ending == .killed)
    #expect(report.killed.isEmpty)
    #expect(await wine.waitForEnd(game))
  }

  @Test func waitsThreeTimesAsLongOnAHeavilyLoadedMac() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    try wine.startProgram("game.exe")
    let started = Date()
    let report = try await wine.server(
      heavilyLoaded: true, periods: WineServer.Periods(grace: 0.3, stop: 5, poll: 0.05)
    ).shutDown()
    #expect(report.stretched)
    #expect(Date().timeIntervalSince(started) >= 0.9)
  }

  @Test func clearsLeftoversOnlyWithNoServerRunning() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    let kept = try wine.startProgram("game.exe")
    #expect(try await wine.server().clearLeftovers().isEmpty)
    #expect(!wine.hasEnded(kept))
    await wine.stopServer()
    #expect(try await wine.server().clearLeftovers() == ["game.exe"])
    #expect(await wine.waitForEnd(kept))
  }

  @Test func clearsAKilledSessionsServerAndPrograms() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    let game = try wine.startProgram("game.exe")
    #expect(try await wine.server().clearKilledSession() == ["game.exe"])
    #expect(wine.calls == ["-k", "-w"])
    #expect(!wine.serverRunning)
    #expect(await wine.waitForEnd(game))
  }

  @Test func aRunBesideAStartedServerWaitsForOnlySystemPrograms() async throws {
    let wine = try FakeWine()
    await wine.startServer()
    try wine.startProgram("services.exe")
    let game = try wine.startProgram("setup.exe", ["sleep", "0.3s"])
    let done = await wine.server().waitForPrograms(until: Date().addingTimeInterval(10))
    #expect(done)
    #expect(await wine.waitForEnd(game))
    let longer = try wine.startProgram("setup.exe")
    #expect(await !wine.server().waitForPrograms(until: Date().addingTimeInterval(0.3)))
    kill(longer, SIGKILL)
  }

  @Test func sumsTheCPUTimeOfWinesPrograms() async throws {
    let wine = try FakeWine()
    let game = try wine.startProgram("game.exe")
    let processes = WineProcesses(wine.installation)
    // Found once it runs as Wine's: it has used some CPU time starting.
    try await waitUntil("the game is one of Wine's processes") {
      processes.cpuTimes()[game] != nil
    }
    let own = try #require(WineProcesses.cpuTime(of: game))
    #expect(own > 0)
    #expect(processes.cpuTime() >= own)
  }
}
