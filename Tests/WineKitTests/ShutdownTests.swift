import Darwin
import Foundation
import Testing

@testable import WineKit

/// @see docs/modules/wine.md § "Sharing a Wine server"
@Suite(.serialized) struct ShutdownTests {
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

  @Test func leavesOutProgramsElsewhere() throws {
    let wine = try FakeWine()
    let elsewhere = try TemporaryFolder()
    // Wine's program, working outside the prefix and the folder it's in.
    try wine.startProgram("other.exe", folder: elsewhere.url)
    // A program not run from Wine's files, in the prefix.
    let copy = elsewhere.url.appending(path: "not-wine")
    try FileManager.default.copyItem(at: wine.bin.appending(path: "wine-program"), to: copy)
    try wine.startProgram("stranger.exe", executable: copy)
    #expect(WineProcesses(wine.installation).list().isEmpty)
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
    wine.serverRunning = true
    let game = try wine.startProgram("game.exe")
    let running = wine.bin.appending(path: "running")
    Task {
      try await Task.sleep(for: .milliseconds(300))
      try FileManager.default.removeItem(at: running)
    }
    let report = try await wine.server(
      periods: WineServer.Periods(grace: 10, stop: 1, poll: 0.05)
    ).shutDown()
    #expect(report.ending == .byItself)
    #expect(wine.calls == ["-w"])
    // A program the server's end left behind is killed last.
    #expect(report.killed == ["game.exe"])
    #expect(wine.waitForEnd(game))
  }

  @Test func onlySystemProgramsLeftGoesStraightOnToKill() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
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
    #expect(wine.waitForEnd(services))
  }

  @Test func aNamedLeftoverCountsAsDone() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
    let helper = try wine.startProgram("steamwebhelper.exe")
    let report = try await wine.server(
      leftovers: ["steamwebhelper.exe"],
      periods: WineServer.Periods(grace: 10, stop: 2, poll: 0.05)
    ).shutDown()
    #expect(report.ending == .killed)
    #expect(wine.calls.filter { $0 != "-w" } == ["-k"])
    #expect(wine.waitForEnd(helper))
  }

  @Test func aRunningProgramIsWaitedForThenKilled() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
    wine.ignoresK = true
    let game = try wine.startProgram("game.exe")
    let report = try await wine.server().shutDown()
    #expect(report.ending == .killed9)
    #expect(wine.calls == ["-w", "-k", "-w", "-k9", "-w"])
    #expect(report.killed == ["game.exe"])
    #expect(wine.waitForEnd(game))
  }

  @Test func aProgramThatEndsInTheGracePeriodIsntKilled() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
    let game = try wine.startProgram("game.exe", ["sleep", "0.3s"])
    let report = try await wine.server(
      periods: WineServer.Periods(grace: 5, stop: 1, poll: 0.05)
    ).shutDown()
    #expect(report.ending == .killed)
    #expect(report.killed.isEmpty)
    #expect(wine.waitForEnd(game))
  }

  @Test func waitsThreeTimesAsLongOnAHeavilyLoadedMac() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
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
    wine.serverRunning = true
    let kept = try wine.startProgram("game.exe")
    #expect(try await wine.server().clearLeftovers().isEmpty)
    #expect(!wine.hasEnded(kept))
    wine.serverRunning = false
    #expect(try await wine.server().clearLeftovers() == ["game.exe"])
    #expect(wine.waitForEnd(kept))
  }

  @Test func clearsAKilledSessionsServerAndPrograms() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
    let game = try wine.startProgram("game.exe")
    #expect(try await wine.server().clearKilledSession() == ["game.exe"])
    #expect(wine.calls == ["-k0", "-k", "-w"])
    #expect(!wine.serverRunning)
    #expect(wine.waitForEnd(game))
  }

  @Test func aRunBesideAStartedServerWaitsForOnlySystemPrograms() async throws {
    let wine = try FakeWine()
    wine.serverRunning = true
    try wine.startProgram("services.exe")
    let game = try wine.startProgram("setup.exe", ["sleep", "0.3s"])
    let done = await wine.server().waitForPrograms(until: Date().addingTimeInterval(10))
    #expect(done)
    #expect(wine.waitForEnd(game))
    let longer = try wine.startProgram("setup.exe")
    #expect(await !wine.server().waitForPrograms(until: Date().addingTimeInterval(0.3)))
    kill(longer, SIGKILL)
  }

  @Test func sumsTheCPUTimeOfWinesPrograms() throws {
    let wine = try FakeWine()
    try wine.startProgram("game.exe")
    #expect(WineProcesses(wine.installation).cpuTime() >= 0)
    #expect(WineProcesses.cpuTime(of: getpid()) ?? 0 > 0)
  }
}
