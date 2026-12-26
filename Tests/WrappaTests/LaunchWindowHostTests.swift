import Foundation
import Testing
import WineKit
import WrappaExtensionKit

@testable import WrappaWineHandlers

/// docs/modules/wine/running-programs.md § "A program's windows in the app's own"
@Suite struct LaunchWindowHostTests {
  /// A host that records what it's asked, and gives an environment or fails.
  final class FakeHost: LaunchWindowHost, @unchecked Sendable {
    let fails: Bool
    private let lock = NSLock()
    private var asked: [(URL, Set<String>, ClosingAsked)] = []

    init(fails: Bool = false) { self.fails = fails }

    var calls: [(URL, Set<String>, ClosingAsked)] { lock.withLock { asked } }

    func hostPrograms(
      wineFolder: URL, wineFeatures: Set<String>, askingBeforeClosing: ClosingAsked,
      log: @escaping @Sendable (String) -> Void
    ) async throws -> [String: String] {
      lock.withLock { asked.append((wineFolder, wineFeatures, askingBeforeClosing)) }
      if fails { throw WineError("no service") }
      return ["WINEMAC_HOST_SERVICE": "com.example.wine-host.1", "WINE_HOST_PID": "1"]
    }
  }

  /// Lines logged, kept for a test to read.
  final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []
    var all: [String] { lock.withLock { kept } }
    func add(_ line: String) { lock.withLock { kept.append(line) } }
  }

  static let wine = WineRunner.HostedWine(
    folder: URL(fileURLWithPath: "/Applications/Game.app/Contents/SharedSupport/wine"),
    features: [.appEmbedded, .viewLayer], version: "macfixes-11.23-build4")

  /// A `RUN wine` at launch is hosted whenever the Wine has app-embedded: its program is
  /// given the host's environment.
  @Test func aProgramIsGivenTheHostsEnvironment() async throws {
    let host = FakeHost()
    let lines = Lines()
    let environment = try await WineRunner.hostEnvironment(
      windows: "app", asking: ClosingAsked(programs: ["Game.exe"]), host: host, wine: Self.wine,
      log: lines.add)
    #expect(environment["WINEMAC_HOST_SERVICE"] == "com.example.wine-host.1")
    #expect(host.calls.count == 1)
    #expect(host.calls.first?.0 == Self.wine.folder)
    #expect(host.calls.first?.1 == ["app-embedded", "view-layer"])
    #expect(host.calls.first?.2 == ClosingAsked(programs: ["game.exe"]))
  }

  /// `--windows=wine` keeps Wine's own windows: the host isn't asked.
  @Test func windowsWineKeepsWinesOwnWindows() async throws {
    let host = FakeHost()
    let environment = try await WineRunner.hostEnvironment(
      windows: "wine", asking: .none, host: host, wine: Self.wine, log: { _ in })
    #expect(environment.isEmpty)
    #expect(host.calls.isEmpty)
  }

  /// With no host (a headless launch), a program runs as it always has.
  @Test func noHostRunsTheProgramAsBefore() async throws {
    let environment = try await WineRunner.hostEnvironment(
      windows: "app", asking: .none, host: nil, wine: Self.wine, log: { _ in })
    #expect(environment.isEmpty)
  }

  /// A Wine without app-embedded shows Wine's own windows, saying so in the launch's log.
  @Test func aWineWithoutAppEmbeddedKeepsItsOwnWindowsSayingSo() async throws {
    let host = FakeHost()
    let lines = Lines()
    var wine = Self.wine
    wine.features = [.viewLayer]
    wine.version = "macfixes-11.22-build1"
    let environment = try await WineRunner.hostEnvironment(
      windows: "app", asking: .none, host: host, wine: wine, log: lines.add)
    #expect(environment.isEmpty)
    #expect(host.calls.isEmpty)
    #expect(lines.all.contains { $0.contains("macfixes-11.22-build1 hasn't app-embedded") })
  }

  /// A host that fails leaves the program in Wine's own windows, saying why.
  @Test func aHostThatFailsLeavesWinesOwnWindows() async throws {
    let lines = Lines()
    let environment = try await WineRunner.hostEnvironment(
      windows: "app", asking: .none, host: FakeHost(fails: true), wine: Self.wine,
      log: lines.add)
    #expect(environment.isEmpty)
    #expect(lines.all.contains { $0.contains("no service") })
  }

  /// `--ask-before-closing`: bare for every program, `=<exe>` for that exe's windows alone,
  /// compared without regard to case; repeated, each adds.
  @Test func whichProgramsAskBeforeClosing() {
    let one = ClosingAsked(programs: ["Game.exe"])
    #expect(one.asks("game.EXE"))
    #expect(!one.asks("launcher.exe"))
    #expect(ClosingAsked(everyProgram: true).asks("launcher.exe"))
    #expect(!ClosingAsked.none.asks("Game.exe"))
    let both = one.adding(ClosingAsked(programs: ["Editor.exe"]))
    #expect(both.asks("editor.exe") && both.asks("game.exe") && !both.asks("x.exe"))
    #expect(one.adding(ClosingAsked(everyProgram: true)).asks("x.exe"))
  }
}
