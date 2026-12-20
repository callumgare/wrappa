import Foundation
import Testing
import WineHostProtocol

import let WrappaTestSupport.testTemporaryDirectory

@testable import WineHostKit

/// What a driver in another process can make the host hold or let go of: its rights are
/// checked here, in the host's own rights space.
/// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service"
@MainActor @Suite struct RightsTests {
  let service: WineHostService
  let host = RecordingHost()

  init() throws {
    service = try WineHostService(name: uniqueServiceName(), wineFolder: OutsideDriver.folder())
    service.start(delegate: host)
  }

  /// Starts an outside driver and waits for the host to take it.
  func connected(forgingServiceNotice victim: mach_port_t? = nil) async throws -> (
    OutsideDriver, WineHostConnection
  ) {
    let driver = try OutsideDriver(service: service.name, forgingServiceNotice: victim)
    let hello = await driver.line()
    #expect(hello?.hasPrefix("hello 1 ") == true, "\(hello ?? "nothing")")
    #expect(await host.until { !host.connections.isEmpty })
    return (driver, try #require(host.connections.last))
  }

  /// Waits for the window_destroy the driver sends as a mark: everything it sent before has
  /// been handled.
  func mark(_ window: UInt32, _ driver: OutsideDriver) async {
    #expect(await driver.ask("mark \(window)") == "ok")
    #expect(
      await host.until {
        host.messages.contains {
          if case .windowDestroy(let ref) = $0 { return ref.window == window }
          return false
        }
      })
  }

  /// A dead-name notice is the kernel's only: one another process forges, naming any right
  /// of the host's, is destroyed, and the right and the connection stay. The kernel's own,
  /// when the driver goes, still ends the connection.
  @Test func aForgedDeadNameNoticeLetsGoOfNothing() async throws {
    defer { service.stop() }
    var victim = mach_port_t(MACH_PORT_NULL)
    #expect(wmh_port_make(&victim) == KERN_SUCCESS)
    defer { wmh_port_destroy(victim) }
    let (driver, connection) = try await connected(forgingServiceNotice: victim)
    let driverReferences = sendReferences(connection.driver)
    #expect(driverReferences > 0)
    #expect(sendReferences(victim) == 1)
    for command in [
      "forge \(connection.driver)", "forge-complex \(connection.driver)",
      "forge-long \(connection.driver)", "forge \(victim)",
    ] {
      #expect(await driver.ask(command) == "ok", "\(command)")
    }
    await mark(42, driver)
    #expect(sendReferences(connection.driver) == driverReferences)
    #expect(sendReferences(victim) == 1)
    #expect(connection.isConnected)
    #expect(host.disconnections.isEmpty)
    // The complex one's send-once right was destroyed, not kept.
    #expect(await driver.ask("sorights") == "0")
    await driver.finish()
    #expect(await host.until { host.disconnections.count == 1 })
    #expect(!connection.isConnected)
  }

  /// Whatever a message brings beyond the one right the protocol hands on is destroyed: a
  /// reply right, a send-once or receive right where a send right belongs.
  @Test func messagesLeaveNoRightsBehind() async throws {
    defer { service.stop() }
    let (driver, _) = try await connected()
    #expect(await driver.ask("reply-ports 100") == "ok")
    #expect(await driver.ask("send-once-descriptor") == "ok")
    #expect(await driver.ask("receive-descriptor") == "ok")
    await mark(43, driver)
    #expect(await driver.ask("sorights") == "0")
    #expect(await driver.ask("receive-gone") == "dead")
    // A descriptor that isn't a send right refuses its message whole.
    #expect(
      !host.messages.contains {
        if case .surfaceAdd = $0 { return true }
        return false
      })
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - who may connect
  @Test func anOutsideProcessIsKnownByItsAuditToken() async throws {
    defer { service.stop() }
    let (driver, connection) = try await connected()
    #expect(connection.processIdentifier == driver.process.processIdentifier)
    #expect(connection.exeName == "Outside.exe")
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - who may connect
  @Test func anOutsideProcessOutsideTheWineFolderIsRefused() async throws {
    let elsewhere = try WineHostService(
      name: uniqueServiceName(),
      wineFolder: testTemporaryDirectory.appending(path: "no-wine-here"))
    let other = RecordingHost()
    elsewhere.start(delegate: other)
    defer { elsewhere.stop() }
    let driver = try OutsideDriver(service: elsewhere.name)
    #expect(await driver.line() == "hello 0 0")
    #expect(other.connections.isEmpty)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - one connection for each process
  @Test func aSecondHelloFromAConnectedProcessIsRefused() async throws {
    defer { service.stop() }
    let (driver, _) = try await connected()
    #expect(await driver.ask("hello-again") == "hello 0")
    try await Task.sleep(for: .milliseconds(50))
    #expect(host.connections.count == 1)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - stopping
  @Test func stoppingEndsEveryConnection() async throws {
    let (first, _) = try await connected()
    let (second, _) = try await connected()
    #expect(await host.until { host.connections.count == 2 })
    service.stop()
    #expect(await host.until { host.disconnections.count == 2 })
    #expect(host.connections.allSatisfy { !$0.isConnected })
    await first.finish()
    await second.finish()
  }
}
