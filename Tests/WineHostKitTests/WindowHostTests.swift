import AppKit
import IOSurface
import Testing
import WineHostProtocol

@testable import WineHostKit

/// The AppKit host, its windows made but never ordered front: what it does with what the
/// driver sends, and what it sends back.
/// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows"
@MainActor @Suite struct WindowHostTests {
  let service: WineHostService
  let host: WineWindowHost
  let driver = FakeDriver()

  init() throws {
    _ = NSApplication.shared
    service = try WineHostService(name: uniqueServiceName(), wineFolder: FakeDriver.runnerFolder)
    host = WineWindowHost(service: service, clock: WineHostClock(hostEventTime: true))
  }

  /// Connects the driver and makes window 7, a 200x100 content area with `features`.
  func window(
    features: UInt32 = UInt32(WMH_WF_TITLE_BAR) | UInt32(WMH_WF_RESIZABLE), state: UInt32 = 0
  ) async throws -> WineProgramWindow {
    _ = try await driver.hello(service: service.name)
    var create = wmh_window_create()
    create.window = 7
    create.features = features
    create.state = state
    create.frame = wmh_rect(x: 100, y: 200, width: 200, height: 100)
    driver.send(WMH_KIND_WINDOW_CREATE, create)
    #expect(await until { !host.programWindows.isEmpty })
    return try #require(host.programWindows.first)
  }

  /// Registers surface `id`, 4x2 pixels.
  func addSurface(_ id: wmh_surface_id) throws {
    let surface = try #require(
      IOSurfaceCreate(
        [
          kIOSurfaceWidth: 4, kIOSurfaceHeight: 2, kIOSurfaceBytesPerElement: 4,
          kIOSurfacePixelFormat: WMH_PIXEL_BGRA8,
        ] as CFDictionary))
    let port = IOSurfaceCreateMachPort(surface)
    driver.send(
      WMH_KIND_SURFACE_ADD,
      wmh_surface_add(surface: id, width: 4, height: 2, pixel_format: WMH_PIXEL_BGRA8),
      port: port)
    wmh_port_release(port)
  }

  func frameReady(_ id: wmh_surface_id, width: UInt32 = 4, height: UInt32 = 2) {
    var ready = wmh_window_frame_ready()
    ready.window = 7
    ready.surface = id
    ready.width = width
    ready.height = height
    driver.send(WMH_KIND_WINDOW_FRAME_READY, ready)
  }

  func released(within limit: Duration = .seconds(5)) async -> wmh_surface_id? {
    await driver.receive(within: limit) { $0.kind == UInt32(WMH_KIND_SURFACE_RELEASE) }?
      .load(wmh_surface_ref.self).surface
  }

  func until(within limit: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + limit
    while !condition() {
      if ContinuousClock.now >= deadline { return false }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return true
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a frame whose size isn't its surface's
  @Test func aFrameWhoseSizeIsntItsSurfacesIsDroppedAndTheSurfaceGivenBack() async throws {
    defer { service.stop() }
    let window = try await window()
    try addSurface(3)
    frameReady(3, width: 8)
    #expect(await released() == 3)
    #expect(window.hosted.shownSurface == 0)
    #expect(window.hosted.pictureLayer.contents == nil)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a surface is given back once a newer picture has replaced it
  @Test func aSurfaceIsGivenBackOnceANewerPictureReplacesIt() async throws {
    defer { service.stop() }
    let window = try await window()
    try addSurface(3)
    try addSurface(4)
    frameReady(3)
    #expect(await until { window.hosted.shownSurface == 3 })
    #expect(await released(within: .milliseconds(200)) == nil)
    frameReady(4)
    #expect(await released() == 3)
    #expect(window.hosted.shownSurface == 4)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - a connection ends when its process goes
  @Test func aConnectionEndingClosesItsWindows() async throws {
    defer { service.stop() }
    let window = try await window()
    driver.close()
    #expect(await until { host.programWindows.isEmpty })
    #expect(window.delegate == nil)
    #expect(!window.isVisible)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The pointer" - a system cursor the driver names
  @Test func aSystemCursorIsNamedAsNSCursorsClassMethodAndAnythingElseIsTheArrow() {
    #expect(WineWindowHost.systemCursor(named: "IBeamCursor") == NSCursor.iBeam)
    #expect(WineWindowHost.systemCursor(named: "pointingHandCursor") == NSCursor.pointingHand)
    #expect(WineWindowHost.systemCursor(named: "crosshairCursor") == NSCursor.crosshair)
    for name in [
      "", "arrow", "dealloc", "hide", "new", "alloc", "class", "setHiddenUntilMouseMoves:",
      "noSuchCursor", "IBeamCursor:", "release Cursor", "../Cursor",
    ] {
      #expect(WineWindowHost.systemCursor(named: name) == NSCursor.arrow, "\(name)")
    }
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - resizable only when the program says
  @Test func aWindowIsResizableOnlyWhenTheProgramLetsIt() {
    let titled = UInt32(WMH_WF_TITLE_BAR)
    #expect(!WineProgramWindow.styleMask(titled).contains(.resizable))
    #expect(WineProgramWindow.styleMask(titled).contains(.miniaturizable))
    #expect(WineProgramWindow.styleMask(titled | UInt32(WMH_WF_RESIZABLE)).contains(.resizable))
    #expect(
      WineProgramWindow.styleMask(titled | UInt32(WMH_WF_MAXIMIZE_BUTTON)).contains(.resizable))
    #expect(WineProgramWindow.styleMask(UInt32(WMH_WF_RESIZABLE)) == .borderless)
  }

  /// The person resizing a maximised window asks the program to restore it, keeping its
  /// frame, and starts no size-move loop.
  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a live resize
  @Test func aLiveResizeOfAMaximisedWindowAsksToRestoreItKeepingItsFrame() async throws {
    defer { service.stop() }
    let window = try await window(
      features: UInt32(WMH_WF_TITLE_BAR) | UInt32(WMH_WF_MAXIMIZE_BUTTON),
      state: UInt32(WMH_WS_MAXIMIZED))
    host.windowDelegate.windowWillStartLiveResize(
      Notification(name: NSWindow.willStartLiveResizeNotification, object: window))
    let asked = try #require(await driver.receive { $0.kind == UInt32(WMH_KIND_EVENT) })
    let event = asked.load(wmh_event.self)
    #expect(event.type == UInt32(WMH_EV_WINDOW_RESTORE_REQUESTED))
    #expect(event.flags == 1)
    let frame = host.contentFrame(of: window)
    #expect(event.frame.x == frame.x && event.frame.y == frame.y)
    #expect(event.frame.width == 200 && event.frame.height == 100)
    host.windowDelegate.windowDidEndLiveResize(
      Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
    #expect(await driver.event(WMH_EV_WINDOW_RESIZE_ENDED, within: .milliseconds(200)) == nil)
  }

  /// Each step of the person's live resize is asked of the program, which may change it.
  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a live resize
  @Test func aLiveResizeAsksTheProgramEachSizeAndUsesItsAnswer() async throws {
    defer { service.stop() }
    let window = try await window()
    host.windowDelegate.windowWillStartLiveResize(
      Notification(name: NSWindow.willStartLiveResizeNotification, object: window))
    #expect(await driver.event(WMH_EV_QUERY_RESIZE_START) != nil)
    let answered = wmh_rect(x: 100, y: 200, width: 320, height: 240)
    let driver = self.driver
    Thread.detachNewThread {
      guard
        let asked = driver.receiveBlocking(where: {
          $0.kind == UInt32(WMH_KIND_EVENT)
            && $0.load(wmh_event.self).type == UInt32(WMH_EV_QUERY_RESIZE_SIZE)
        })
      else { return }
      var reply = wmh_resize_size_reply()
      reply.serial = asked.serial
      reply.frame = answered
      driver.send(WMH_KIND_RESIZE_SIZE_REPLY, reply)
    }
    let proposed = NSSize(width: window.frame.width + 50, height: window.frame.height)
    let size = host.windowDelegate.windowWillResize(window, to: proposed)
    let expected = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 320, height: 240))
    #expect(size == expected.size)
    host.windowDelegate.windowDidEndLiveResize(
      Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
    #expect(await driver.event(WMH_EV_WINDOW_RESIZE_ENDED) != nil)
  }

  /// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a live resize
  @Test func aResizesEdgeIsSentAsWMSizings() {
    #expect(WineWindowHost.edge(left: false, right: true, top: false, bottom: false) == 2)
    #expect(WineWindowHost.edge(left: true, right: false, top: true, bottom: false) == 4)
    #expect(WineWindowHost.edge(left: false, right: false, top: false, bottom: true) == 6)
    #expect(WineWindowHost.edge(left: false, right: true, top: false, bottom: true) == 8)
  }
}
