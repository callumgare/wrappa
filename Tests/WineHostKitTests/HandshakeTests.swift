import Foundation
import Testing
import WineHostProtocol

import let WrappaTestSupport.testTemporaryDirectory

@testable import WineHostKit

/// The service Wine's Mac driver connects to, against a fake driver over Mach ports.
/// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service"
@MainActor @Suite struct HandshakeTests {
  @Test func aProcessOfTheWineFolderIsTakenWithThePortsAndFeaturesAgreed() async throws {
    let service = try WineHostService(
      name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder,
      features: UInt32(WMH_FEATURE_GDI_SURFACES) | UInt32(WMH_FEATURE_INPUT))
    let host = RecordingHost()
    service.start(delegate: host)
    defer { service.stop() }
    let driver = FakeDriver()
    let reply = try await driver.hello(
      service: service.name,
      features: UInt32(WMH_FEATURE_GDI_SURFACES) | UInt32(WMH_FEATURE_VIEW_LAYERS))
    #expect(reply.protocol_version == WMH_PROTOCOL_VERSION)
    #expect(reply.features == UInt32(WMH_FEATURE_GDI_SURFACES))
    #expect(driver.host != mach_port_t(MACH_PORT_NULL))
    #expect(await host.until { host.connections.count == 1 })
    let connection = try #require(host.connections.first)
    #expect(connection.processIdentifier == getpid())
    #expect(connection.exeName == "Game.exe")
    #expect(connection.uses(WMH_FEATURE_GDI_SURFACES))
    #expect(!connection.uses(WMH_FEATURE_VIEW_LAYERS))
  }

  @Test func aProcessRunningABinaryOutsideTheWineFolderIsRefused() async throws {
    let elsewhere = testTemporaryDirectory.appending(path: "no-wine-here")
    let service = try WineHostService(name: uniqueServiceName(), wineFolder: elsewhere)
    let host = RecordingHost()
    service.start(delegate: host)
    defer { service.stop() }
    let driver = FakeDriver()
    let reply = try await driver.hello(service: service.name)
    #expect(reply.protocol_version == 0)
    #expect(driver.host == mach_port_t(MACH_PORT_NULL))
    try await Task.sleep(for: .milliseconds(50))
    #expect(host.connections.isEmpty)
  }

  /// A hello naming another process than its sender's, or another version, isn't taken.
  @Test(arguments: [(WMH_PROTOCOL_VERSION + 1, getpid()), (WMH_PROTOCOL_VERSION, getpid() + 1)])
  func aHelloThatDoesntMatchIsRefused(version: UInt32, pid: pid_t) async throws {
    let service = try WineHostService(
      name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder)
    let host = RecordingHost()
    service.start(delegate: host)
    defer { service.stop() }
    let reply = try await FakeDriver().hello(service: service.name, version: version, pid: pid)
    #expect(reply.protocol_version == 0)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - the environment
  @Test func wineIsGivenTheServicesNameAndTheAppsProcessID() throws {
    let name = uniqueServiceName()
    let service = try WineHostService(name: name, wineFolder: FakeDriver.runnerFolder)
    #expect(
      service.environment == [
        "WINEMAC_HOST_SERVICE": name, "WINE_HOST_PID": String(getpid()),
      ])
  }

  @Test func aNameThatsTakenIsRefusedWhenCheckingIn() throws {
    let name = uniqueServiceName()
    let first = try WineHostService(name: name, wineFolder: FakeDriver.runnerFolder)
    #expect(throws: (any Error).self) {
      try WineHostService(name: name, wineFolder: FakeDriver.runnerFolder)
    }
    _ = first
  }

  @Test func aConnectionEndsWhenItsProcessGoes() async throws {
    let service = try WineHostService(
      name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder)
    let host = RecordingHost()
    service.start(delegate: host)
    defer { service.stop() }
    let driver = FakeDriver()
    _ = try await driver.hello(service: service.name)
    #expect(await host.until { host.connections.count == 1 })
    let connection = try #require(host.connections.first)
    driver.close()
    #expect(await host.until { host.disconnections.count == 1 })
    #expect(host.disconnections.first === connection)
    #expect(!connection.isConnected)
    #expect(service.current.isEmpty)
  }

  /// A process that goes before its hello is read is taken, and its connection ends at
  /// once: the host is told of both.
  @Test func aProcessGoneBeforeItsHelloIsReadIsDisconnected() async throws {
    let service = try WineHostService(
      name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder)
    let driver = FakeDriver()
    try driver.sendHello(service: service.name)
    driver.close()
    let host = RecordingHost()
    service.start(delegate: host)
    defer { service.stop() }
    #expect(await host.until { host.disconnections.count == 1 })
    #expect(host.connections.count == 1)
    #expect(host.disconnections.first === host.connections.first)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - released without stopping
  @Test func aServiceReleasedWithoutStoppingEndsItsConnections() async throws {
    var service: WineHostService? = try WineHostService(
      name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder)
    let host = RecordingHost()
    service?.start(delegate: host)
    let driver = FakeDriver()
    _ = try await driver.hello(service: try #require(service).name)
    #expect(await host.until { host.connections.count == 1 })
    service = nil
    #expect(await host.until { host.disconnections.count == 1 })
    #expect(host.connections.allSatisfy { !$0.isConnected })
  }
}
