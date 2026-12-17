import Foundation
import IOSurface
import Testing
import WineHostProtocol

@testable import WineHostKit

/// Messages both ways, as the protocol header's structs, against a fake driver.
/// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service"
@MainActor @Suite struct MessageTests {
  let service: WineHostService
  let host = RecordingHost()

  init() throws {
    service = try WineHostService(name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder)
    service.start(delegate: host)
  }

  func connected() async throws -> (FakeDriver, WineHostConnection) {
    let driver = FakeDriver()
    _ = try await driver.hello(service: service.name)
    #expect(await host.until { !host.connections.isEmpty })
    return (driver, try #require(host.connections.last))
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - in order, on the main actor
  @Test func theDriversMessagesReachTheHostInOrderAsTheirStructs() async throws {
    defer { service.stop() }
    let (driver, _) = try await connected()
    var create = wmh_window_create()
    create.window = 7
    create.features = UInt32(WMH_WF_TITLE_BAR) | UInt32(WMH_WF_CLOSE_BUTTON)
    create.frame = wmh_rect(x: 10, y: 20, width: 640, height: 480)
    create.hwnd = 0x1234
    driver.send(WMH_KIND_WINDOW_CREATE, create)
    var title = wmh_window_title()
    title.window = 7
    withUnsafeMutableBytes(of: &title.title) { bytes in
      for (index, byte) in "Notepad — ünïcode".utf8.enumerated() { bytes[index] = byte }
    }
    driver.send(WMH_KIND_WINDOW_TITLE, title)
    let surface = try #require(
      IOSurfaceCreate(
        [
          kIOSurfaceWidth: 4, kIOSurfaceHeight: 2, kIOSurfaceBytesPerElement: 4,
          kIOSurfacePixelFormat: WMH_PIXEL_BGRA8,
        ] as CFDictionary))
    let surfacePort = IOSurfaceCreateMachPort(surface)
    driver.send(
      WMH_KIND_SURFACE_ADD,
      wmh_surface_add(surface: 3, width: 4, height: 2, pixel_format: WMH_PIXEL_BGRA8),
      port: surfacePort)
    wmh_port_release(surfacePort)
    var ready = wmh_window_frame_ready()
    ready.window = 7
    ready.surface = 3
    ready.width = 4
    ready.height = 2
    driver.send(WMH_KIND_WINDOW_FRAME_READY, ready)
    driver.send(
      WMH_KIND_VIEW_LAYER,
      wmh_view_layer(view: 2, context: 0xBEEF, contents_scale: 2, reserved: (0, 0)))
    driver.send(
      WMH_KIND_CURSOR_CLIP,
      wmh_cursor_clip(clipped: 1, reserved: 0, rect: wmh_rect(x: 1, y: 2, width: 3, height: 4)))
    driver.send(WMH_KIND_WINDOW_HIDE, wmh_window_ref(window: 7, reserved: 0))

    #expect(await host.until { host.messages.count == 7 })
    guard host.messages.count == 7 else { return }
    guard case .windowCreate(let created) = host.messages[0] else {
      Issue.record("first: \(host.messages[0])")
      return
    }
    #expect(created.window == 7 && created.hwnd == 0x1234)
    #expect(created.frame.width == 640 && created.frame.y == 20)
    #expect(created.features == UInt32(WMH_WF_TITLE_BAR) | UInt32(WMH_WF_CLOSE_BUTTON))
    guard case .windowTitle(7, let text) = host.messages[1] else {
      Issue.record("second: \(host.messages[1])")
      return
    }
    #expect(text == "Notepad — ünïcode")
    guard case .surfaceAdd(let added, let received) = host.messages[2] else {
      Issue.record("third: \(host.messages[2])")
      return
    }
    #expect(added.surface == 3 && added.width == 4 && added.pixel_format == WMH_PIXEL_BGRA8)
    #expect(received.map(IOSurfaceGetID) == IOSurfaceGetID(surface))
    guard case .windowFrameReady(let frame) = host.messages[3] else {
      Issue.record("fourth: \(host.messages[3])")
      return
    }
    #expect(frame.surface == 3 && frame.window == 7)
    guard case .viewLayer(let layer) = host.messages[4] else {
      Issue.record("fifth: \(host.messages[4])")
      return
    }
    #expect(layer.context == 0xBEEF && layer.contents_scale == 2)
    guard case .cursorClip(let clip) = host.messages[5] else {
      Issue.record("sixth: \(host.messages[5])")
      return
    }
    #expect(clip.clipped == 1 && clip.rect.height == 4)
    guard case .windowHide(let hidden) = host.messages[6] else {
      Issue.record("seventh: \(host.messages[6])")
      return
    }
    #expect(hidden.window == 7)
  }

  /// A message shorter than its kind's struct is dropped; an unknown kind is ignored.
  @Test func aShortMessageIsDroppedAndAnUnknownOneIgnored() async throws {
    defer { service.stop() }
    let (driver, _) = try await connected()
    driver.send(WMH_KIND_WINDOW_FRAME, UInt32(7))
    driver.send(999, UInt64(1))
    driver.send(WMH_KIND_WINDOW_DESTROY, wmh_window_ref(window: 7, reserved: 0))
    // A connection's messages arrive in order: once this one has, the others have too.
    driver.send(WMH_KIND_WINDOW_DESTROY, wmh_window_ref(window: 8, reserved: 0))
    #expect(await host.until { host.messages.count >= 2 })
    let destroyed: [UInt32] = host.messages.compactMap {
      if case .windowDestroy(let destroyed) = $0 { destroyed.window } else { nil }
    }
    #expect(host.messages.count == 2 && destroyed == [7, 8], "\(host.messages)")
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - answers a call nobody handles as unsupported
  @Test func callsAreAnsweredWithTheirSerialsOrAsUnsupported() async throws {
    defer { service.stop() }
    let (driver, _) = try await connected()
    host.answer = { message in
      guard case .displaysGet = message else { return nil }
      var displays = wmh_reply_displays()
      displays.count = 1
      displays.displays.0.frame = wmh_rect(x: 0, y: 0, width: 1512, height: 945)
      displays.displays.0.pixels_wide = 3024
      return .displays(displays)
    }
    driver.send(WMH_KIND_DISPLAYS_GET, serial: 41)
    let answered = try #require(await driver.receive())
    #expect(answered.kind == UInt32(WMH_KIND_REPLY) && answered.serial == 41)
    #expect(answered.load(wmh_reply.self).status == WMH_STATUS_OK)
    let displays = answered.load(wmh_reply_displays.self, at: MemoryLayout<wmh_reply>.size)
    #expect(displays.count == 1 && displays.displays.0.frame.width == 1512)
    #expect(displays.displays.0.pixels_wide == 3024)

    driver.send(
      WMH_KIND_IME_KEY, wmh_ime_key(keycode: 0, modifiers: 0, repeat: 0, reserved: 0), serial: 42)
    driver.send(999, UInt32(0), serial: 43)
    for serial in [UInt32(42), 43] {
      let reply = try #require(await driver.receive())
      #expect(reply.kind == UInt32(WMH_KIND_REPLY) && reply.serial == serial)
      #expect(reply.load(wmh_reply.self).status == WMH_STATUS_UNSUPPORTED)
    }
  }

  @Test func theHostsEventsAndReleasesReachTheDriverAsTheirStructs() async throws {
    defer { service.stop() }
    let (driver, connection) = try await connected()
    var event = wmh_event()
    event.type = UInt32(WMH_EV_MOUSE_BUTTON)
    event.window = 7
    event.time = 12.5
    event.x = 100
    event.y = 50
    event.button = 1
    event.pressed = 1
    #expect(connection.send(event))
    #expect(connection.releaseSurface(3))
    let sent = try #require(await driver.receive())
    #expect(sent.kind == UInt32(WMH_KIND_EVENT))
    let received = sent.load(wmh_event.self)
    #expect(received.type == UInt32(WMH_EV_MOUSE_BUTTON) && received.window == 7)
    #expect(received.time == 12.5 && received.x == 100 && received.button == 1)
    let released = try #require(await driver.receive())
    #expect(released.kind == UInt32(WMH_KIND_SURFACE_RELEASE))
    #expect(released.load(wmh_surface_ref.self).surface == 3)
  }

  /// The driver's answers to the host's questions are kept where a wait reads them, not
  /// handed to the main actor, which is waiting: the main queue doesn't run meanwhile, and
  /// the answer, sent only once the wait has begun, still reaches it.
  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a drag onto a window
  @Test func theDriversAnswersToResizesAndDragsAreKeptForTheWait() async throws {
    defer { service.stop() }
    let (driver, connection) = try await connected()
    let serial = connection.nextSerial()
    var query = wmh_event()
    query.type = UInt32(WMH_EV_QUERY_RESIZE_SIZE)
    query.window = 7
    query.frame = wmh_rect(x: 0, y: 0, width: 500, height: 300)
    query.flags = WMH_WMSZ_BOTTOMRIGHT
    let frame = wmh_rect(x: 0, y: 0, width: 640, height: 480)
    answering(driver) { asked in
      #expect(asked.load(wmh_event.self).flags == WMH_WMSZ_BOTTOMRIGHT)
      driver.send(
        WMH_KIND_RESIZE_SIZE_REPLY,
        wmh_resize_size_reply(serial: asked.serial, reserved: 0, frame: frame))
    }
    let order = WaitOrder()
    DispatchQueue.main.async { order.mainQueueRan(waited: order.waited) }
    connection.send(query, serial: serial)
    #expect(connection.answer(to: serial, within: .seconds(2)) == .resizeSize(frame))
    order.waited = true
    #expect(await host.until { order.ran })
    #expect(order.ranAfterTheWait, "the main queue ran inside the wait")

    var drag = wmh_drag()
    drag.type = WMH_DRAG_UPDATE
    drag.window = 7
    answering(driver) { step in
      #expect(step.kind == UInt32(WMH_KIND_DRAG))
      driver.send(
        WMH_KIND_DRAG_DONE, wmh_drag_done(serial: step.serial, accepted: 1, ops: 1, reserved: 0))
    }
    let dragSerial = connection.send(drag)
    #expect(
      connection.answer(to: dragSerial, within: .seconds(2)) == .drag(accepted: true, operations: 1)
    )
    #expect(host.messages.isEmpty)
    #expect(connection.answer(to: 999, within: .milliseconds(20)) == nil)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - a late or unknown answer is dropped
  @Test func onlyAnswersStillWaitedOnAreKept() async throws {
    defer { service.stop() }
    let (_, connection) = try await connected()
    let frame = wmh_rect(x: 0, y: 0, width: 1, height: 1)
    #expect(!connection.keep(.resizeSize(frame), for: 12345))
    var query = wmh_event()
    query.type = UInt32(WMH_EV_QUERY_RESIZE_SIZE)
    let serial = connection.nextSerial()
    connection.send(query, serial: serial)
    #expect(connection.answer(to: serial, within: .milliseconds(10)) == nil)
    #expect(!connection.keep(.resizeSize(frame), for: serial))
    #expect(connection.answer(to: serial, within: .milliseconds(10)) == nil)
  }

  /// Answers the next question (an event with a serial, or a drag) from a thread of its
  /// own, while the main thread waits.
  func answering(_ driver: FakeDriver, _ body: @escaping @Sendable (FakeDriver.Received) -> Void) {
    Thread.detachNewThread {
      guard let asked = driver.receiveBlocking(where: { $0.serial != 0 }) else { return }
      body(asked)
    }
  }
}

/// Whether a block put on the main queue before a wait ran inside it or after.
final class WaitOrder: @unchecked Sendable {
  var waited = false
  var ran = false
  var ranAfterTheWait = false

  func mainQueueRan(waited: Bool) {
    ran = true
    ranAfterTheWait = waited
  }
}
