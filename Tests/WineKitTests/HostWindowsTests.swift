import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// Which programs' windows go to a host, chosen through `WineKit` by a caller using
/// `WineHostKit`.
/// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - which programs go to the host
@Suite struct HostWindowsTests {
  @Test func oneProgramsWindowsGoToTheHostThroughItsAppDefaults() async throws {
    let app = try LaunchedApp()
    try CallerLauncherTests.giveRecord(app, has: [.appEmbedded])
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    try session.sendWindowsToHost(programs: ["Game.exe"])
    var registry = try PrefixRegistry(prefix: session.place.prefix)
    #expect(
      registry.value(#"HKCU\Software\Wine\AppDefaults\Game.exe\Mac Driver"#, "HostWindows")
        == .string("y"))
    #expect(registry.value(#"HKCU\Software\Wine\Mac Driver"#, "HostWindows") == nil)

    try session.sendWindowsToHost()
    try session.sendWindowsToHost(false, programs: ["Launcher.exe"])
    registry = try PrefixRegistry(prefix: session.place.prefix)
    #expect(registry.value(#"HKCU\Software\Wine\Mac Driver"#, "HostWindows") == .string("y"))
    #expect(
      registry.value(#"HKCU\Software\Wine\AppDefaults\Launcher.exe\Mac Driver"#, "HostWindows")
        == .string("n"))
    try await session.close(server: app.server(session), log: app.log)
  }

  @Test func itsRefusedWithoutAppEmbedded() async throws {
    let app = try LaunchedApp()
    try CallerLauncherTests.giveRecord(app, has: [.activationPolicy])
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    let error = #expect(throws: WineError.self) {
      try session.sendWindowsToHost(programs: ["Game.exe"])
    }
    #expect(error?.message.contains("hasn't app-embedded") == true)
    try await session.close(server: app.server(session), log: app.log)
  }
}
