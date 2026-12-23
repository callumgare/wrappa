import AppKit
import IOSurface
import WineHostProtocol

/// Shows Wine's programs' windows as the app's own: the host side of Wine's Mac driver's
/// host mode (`app-embedded`), on the main actor.
///
/// ```swift
/// let service = try WineHostService(wineFolder: session.installation.wine)
/// let host = WineWindowHost(service: service, clock: WineHostClock(features: features))
/// host.onCloseRequested = { window in host.askToQuit(window, name: "My Game") }
/// host.installWindowMenu()
/// ```
///
/// One window of the app's for each of a program's windows: its GDI surfaces as its
/// picture, its OpenGL views as layers over it, its Metal views as the layer trees they
/// draw in, input and focus, the cursor and where the program confines it, minimising,
/// zooming and fullscreen in a Space, files dragged onto a window, typing through an input
/// method, the keyboard's layout changing, and quitting.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows"
@MainActor
public final class WineWindowHost: WineHostDelegate {
  /// The service Wine connects to; the host starts it.
  public let service: WineHostService
  /// The clock events' times are sent on.
  public let clock: WineHostClock
  /// Asked when the person closes a program's window that isn't a dialog (its red button,
  /// ⌘W); nil closes it at once, as Windows would. ``askToQuit(_:name:)`` asks first.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The close button"
  public var onCloseRequested: ((WineProgramWindow) -> Void)?
  /// Whether a program that makes itself fullscreen (an unowned window without a title bar
  /// covering the main screen) goes into a fullscreen Space; otherwise the menu bar and
  /// the Dock are hidden while it's shown and the app is active.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Fullscreen Spaces"
  public var takesCoveringWindowsToSpaces = true
  /// Called with each window as it's first shown.
  public var onWindowShown: ((WineProgramWindow) -> Void)?

  let log: (String) -> Void
  var states: [ObjectIdentifier: ConnectionState] = [:]
  var windows: [WindowKey: WineProgramWindow] = [:]
  var observers: [NSObjectProtocol] = []
  /// A sheet of the app's is taking key: the program isn't told its window lost focus.
  var sheetTakingKey = false
  lazy var windowDelegate = WineWindowDelegate(host: self)
  /// The window whose confinement holds the pointer now.
  var heldWindowID: ObjectIdentifier?
  /// The last move was a drawing tablet's, whose pen puts the pointer where it is.
  var tabletMoved = false

  struct WindowKey: Hashable {
    let connection: ObjectIdentifier
    let id: UInt32
  }

  /// What the host keeps for one connected process.
  final class ConnectionState {
    let connection: WineHostConnection
    var surfaces: [wmh_surface_id: Surface] = [:]
    var views: [UInt32: HostedLayer] = [:]
    var viewWindows: [UInt32: wmh_window_id] = [:]
    var cursor: NSCursor?
    var cursorHidden = false
    var clip: wmh_rect?
    var imeRect: wmh_rect?
    var askedForDisplays = false
    /// It let a `QUERY_RESIZE_SIZE` go unanswered, and isn't asked again.
    var leavesResizeSizeUnanswered = false
    var lastPointer: (x: Double, y: Double)?

    init(_ connection: WineHostConnection) { self.connection = connection }
  }

  /// A registered surface: the driver's until a frame names it, the host's until it gives
  /// it back.
  struct Surface {
    let surface: IOSurfaceRef?
    let width: UInt32
    let height: UInt32
  }

  /// The host, starting `service` with itself as its delegate.
  public init(
    service: WineHostService, clock: WineHostClock, log: @escaping (String) -> Void = { _ in }
  ) {
    self.service = service
    self.clock = clock
    self.log = log
    observe()
    service.start(delegate: self)
  }

  /// Every program window there is now.
  public var programWindows: [WineProgramWindow] { Array(windows.values) }

  // MARK: WineHostDelegate

  public func connected(_ connection: WineHostConnection) {
    states[ObjectIdentifier(connection)] = ConnectionState(connection)
  }

  public func disconnected(_ connection: WineHostConnection) {
    let id = ObjectIdentifier(connection)
    for (key, window) in windows where key.connection == id {
      destroy(window)
    }
    states.removeValue(forKey: id)
    decidePointer()
  }

  public func received(_ message: WineDriverMessage, from connection: WineHostConnection)
    -> WineHostReply?
  {
    guard let state = states[ObjectIdentifier(connection)] else { return nil }
    switch message {
    case .displaysGet:
      state.askedForDisplays = true
      return .displays(WineHostSpace.displays())
    case .imeKey(let key):
      guard let window = keyWindow(of: connection) else { return nil }
      return .imeKey(window.hosted.handleIME(key))
    case .windowGetFrame, .cursorGet:
      return nil
    default:
      if !handleWindow(message, state) && !handlePicture(message, state) {
        handleOther(message, state)
      }
      return nil
    }
  }

  private func handleOther(_ message: WineDriverMessage, _ state: ConnectionState) {
    switch message {
    case .cursorSet(let set, let name, let image): setCursor(set, name: name, image: image, state)
    case .cursorWarp(let target): warp(to: target, state)
    case .cursorClip(let clip):
      state.clip = clip.clipped != 0 ? clip.rect : nil
      decidePointer()
    case .imeClear: keyWindow(of: state.connection)?.hosted.clearIME()
    case .imeRect(let rect): state.imeRect = rect.rect
    default: break
    }
  }

  // MARK: Events

  /// An event of `type` for `window`, its time from `event` (or now), and, with an event,
  /// the pointer where it is in the protocol's space, kept inside the program's clip.
  func event(_ type: Int, for window: WineProgramWindow?, at event: NSEvent? = nil) -> wmh_event? {
    var sent = wmh_event()
    sent.type = UInt32(type)
    sent.window = window?.windowID ?? 0
    sent.time = clock.time(forTimestamp: event?.timestamp ?? ProcessInfo.processInfo.systemUptime)
    if let event, let window {
      let local = window.hosted.programPoint(
        window.hosted.convert(event.locationInWindow, from: nil))
      var point = (x: window.programFrame.x + local.x, y: window.programFrame.y + local.y)
      if let clip = states[ObjectIdentifier(window.connection)]?.clip {
        point.x = min(max(point.x, clip.x), clip.x + clip.width - 1)
        point.y = min(max(point.y, clip.y), clip.y + clip.height - 1)
      }
      sent.x = point.x
      sent.y = point.y
      states[ObjectIdentifier(window.connection)]?.lastPointer = point
    }
    return sent
  }

  /// Asks the program something about a window, its frame with it (a minimise, a zoom, a
  /// close): the program's latest, unless given.
  func ask(_ type: Int, of window: WineProgramWindow, flags: UInt32 = 0, frame: wmh_rect? = nil) {
    guard var sent = event(type, for: window) else { return }
    sent.frame = frame ?? window.programFrame
    sent.flags = flags
    window.connection.send(sent)
  }

  /// Sends the program the frame its window has now (`WINDOW_FRAME_CHANGED`).
  func tellFrame(of window: WineProgramWindow, _ frame: wmh_rect, flags: UInt32 = 0) {
    guard var sent = event(WMH_EV_WINDOW_FRAME_CHANGED, for: window) else { return }
    sent.frame = frame
    sent.flags = flags
    window.programFrame = frame
    window.connection.send(sent)
  }

  /// Asks every program to quit, as the person's Quit does, with Wine's quit request
  /// (`APP_QUIT_REQUESTED`), which a program answers as it would on Windows.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - quitting
  public func requestQuit() {
    for state in states.values {
      guard var sent = event(WMH_EV_APP_QUIT_REQUESTED, for: nil) else { continue }
      sent.reason = WMH_QUIT_REASON_NONE
      state.connection.send(sent)
    }
  }

  /// Presses a key into a window, as the person pressing it would: a caller's quit or close
  /// keys.
  public func press(keyCode: UInt16, modifiers: CGEventFlags = [], into window: WineProgramWindow) {
    for type in [WMH_EV_KEY_PRESS, WMH_EV_KEY_RELEASE] {
      guard var sent = event(type, for: window) else { continue }
      sent.keycode = UInt32(keyCode)
      sent.modifiers = UInt32(truncatingIfNeeded: modifiers.rawValue)
      window.connection.send(sent)
    }
  }

  func imeRect(of connection: WineHostConnection) -> wmh_rect? {
    states[ObjectIdentifier(connection)]?.imeRect
  }

  // MARK: Notices

  private func observe() {
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.displaysChanged() } })
    observers.append(
      center.addObserver(
        forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil,
        queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.keyboardChanged() } })
    for name in [
      NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
    ] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.activationChanged() }
        })
    }
  }

  /// The input source changed: macOS's own notice doesn't reach the driver in host mode.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Input methods" - the keyboard's layout changing
  private func keyboardChanged() {
    for state in states.values {
      if let sent = event(WMH_EV_KEYBOARD_CHANGED, for: nil) { state.connection.send(sent) }
    }
  }

  private func activationChanged() {
    updatePresentation()
    decidePointer()
  }

  func state(of window: WineProgramWindow) -> ConnectionState? {
    states[ObjectIdentifier(window.connection)]
  }

  func window(_ id: wmh_window_id, of connection: WineHostConnection) -> WineProgramWindow? {
    windows[WindowKey(connection: ObjectIdentifier(connection), id: id)]
  }

  func windows(of connection: WineHostConnection) -> [WineProgramWindow] {
    let id = ObjectIdentifier(connection)
    return windows.filter { $0.key.connection == id }.map(\.value)
  }

  /// The connection's key window, else its biggest shown.
  func keyWindow(of connection: WineHostConnection) -> WineProgramWindow? {
    if let key = NSApp.keyWindow as? WineProgramWindow, key.connection === connection {
      return key
    }
    return windows(of: connection).filter(\.shown).max { $0.frame.area < $1.frame.area }
  }
}

extension NSRect {
  var area: CGFloat { width * height }
}
