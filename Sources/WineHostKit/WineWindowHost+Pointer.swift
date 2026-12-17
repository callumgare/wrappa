import AppKit
import CoreImage
import IOSurface
import WineHostProtocol

// The pointer: where it's held and which cursor shows, decided at every move and every
// change of key, Space, activation, clip or cursor (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The pointer").
extension WineWindowHost {
  /// Decides the pointer now.
  func decidePointer() {
    pointerDecision(at: NSEvent.mouseLocation)
  }

  func pointerMoved(_ event: NSEvent, in window: WineProgramWindow) {
    tabletMoved = event.subtype == .tabletPoint
    pointerDecision(at: NSEvent.mouseLocation)
  }

  /// The window the pointer is decided for: the key window, or, if it's too small to show
  /// anything, its program's biggest one shown.
  func standIn(for window: WineProgramWindow) -> WineProgramWindow? {
    let content = window.contentRect(forFrameRect: window.frame)
    guard content.width < 4 || content.height < 4 else { return window }
    return windows(of: window.connection).filter { $0.shown && $0 !== window }
      .max { $0.frame.area < $1.frame.area }
  }

  /// Whether a window is fullscreen: in a Space, or covering its screen.
  func isFullscreen(_ window: WineProgramWindow) -> Bool {
    if window.inSpace { return true }
    guard let screen = window.screen else { return false }
    return window.frame.contains(screen.frame)
  }

  private func pointerDecision(at location: NSPoint) {
    guard let key = NSApp.keyWindow as? WineProgramWindow, NSApp.isActive,
      let window = standIn(for: key)
    else {
      for window in windows.values { confine(window, to: nil) }
      return
    }
    for other in windows.values where other !== window { confine(other, to: nil) }
    let under = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
    let overWindow = under == window.windowNumber
    let content = window.convertToScreen(window.hosted.convert(window.hosted.bounds, to: nil))
    let picture = window.convertToScreen(
      window.hosted.convert(window.hosted.pictureRect, to: nil))
    let overContent = overWindow && content.contains(location)
    if isFullscreen(window), let screen = window.screen {
      let atEdge = location.y <= screen.frame.minY + 1 || location.y >= screen.frame.maxY - 1
      if overContent, picture.contains(location), !atEdge {
        // Held at the picture's sides, the screen's whole height.
        let hold = NSRect(
          x: picture.minX, y: screen.frame.minY, width: picture.width, height: screen.frame.height)
        confine(window, to: hold)
        return showCursor(programs: true, window)
      }
      confine(window, to: nil)
      return showCursor(programs: overContent || atEdge, window)
    }
    confine(window, to: nil)
    showCursor(programs: overContent, window)
  }

  /// Shows the program's cursor, or the arrow, set outright: a cursor the program hid
  /// otherwise stays hidden over the revealed menu bar.
  private func showCursor(programs: Bool, _ window: WineProgramWindow) {
    let state = state(of: window)
    let cursor: NSCursor =
      programs ? (state?.cursorHidden == true ? Self.invisible : state?.cursor ?? .arrow) : .arrow
    if NSCursor.current != cursor { cursor.set() }
  }

  /// Holds the pointer to `rect` (Cocoa's screen points) with the window's mouse
  /// confinement, which macOS keeps without warping; nil lets it go.
  private func confine(_ window: WineProgramWindow, to rect: NSRect?) {
    let selector = NSSelectorFromString("setMouseConfinementRect:")
    guard window.responds(to: selector), let method = window.method(for: selector) else { return }
    typealias Setter = @convention(c) (AnyObject, Selector, NSRect) -> Void
    let set = unsafeBitCast(method, to: Setter.self)
    let local = rect.map { window.convertFromScreen($0) } ?? .zero
    set(window, selector, local)
    if rect != nil {
      heldWindowID = ObjectIdentifier(window)
    } else if heldWindowID
      == ObjectIdentifier(window)
    {
      heldWindowID = nil
    }
  }

  /// Whether the pointer is held now, in `window`.
  func isHeld(_ window: WineProgramWindow) -> Bool { heldWindowID == ObjectIdentifier(window) }

  static let invisible = NSCursor(
    image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)

  // MARK: The program's cursor and warps

  func setCursor(
    _ set: wmh_cursor_set, name: String, image: IOSurfaceRef?, _ state: ConnectionState
  ) {
    state.cursorHidden = set.type == WMH_CURSOR_HIDDEN
    switch set.type {
    case WMH_CURSOR_SYSTEM: state.cursor = Self.systemCursor(named: name)
    case WMH_CURSOR_IMAGE:
      state.cursor = image.flatMap { Self.cursor($0, hotSpot: NSPoint(x: set.hot_x, y: set.hot_y)) }
    default: break
    }
    decidePointer()
  }

  /// A system cursor the driver names as `NSCursor`'s class method (`IBeamCursor`,
  /// `_moveCursor`); the arrow for any name that isn't one. The name comes from another
  /// process, so it's called only when it's an identifier ending in `Cursor` that
  /// `NSCursor` answers as a class method taking nothing and returning an object, and kept
  /// only when that's an `NSCursor`.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The pointer" - a system cursor the driver names
  static func systemCursor(named name: String) -> NSCursor {
    let identifier = name.unicodeScalars.allSatisfy {
      $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_")
    }
    guard identifier, name.hasSuffix("Cursor") else { return .arrow }
    let selector = NSSelectorFromString(name)
    guard (NSCursor.self as AnyObject).responds(to: selector),
      let method = class_getClassMethod(NSCursor.self, selector),
      method_getNumberOfArguments(method) == 2
    else { return .arrow }
    var returns = [CChar](repeating: 0, count: 16)
    method_getReturnType(method, &returns, returns.count)
    guard returns.first == CChar(UInt8(ascii: "@")) else { return .arrow }
    return NSCursor.perform(selector)?.takeUnretainedValue() as? NSCursor ?? .arrow
  }

  /// An image cursor: one point per image pixel, its hot spot in image pixels.
  static func cursor(_ surface: IOSurfaceRef, hotSpot: NSPoint) -> NSCursor? {
    let image = CIImage(ioSurface: surface)
    guard let picture = CIContext().createCGImage(image, from: image.extent) else { return nil }
    let size = NSSize(width: picture.width, height: picture.height)
    return NSCursor(image: NSImage(cgImage: picture, size: size), hotSpot: hotSpot)
  }

  /// The program moved the pointer: carried out only while it's held, or over the window
  /// of a program that confines it nowhere; never for a tablet's pen.
  func warp(to warp: wmh_cursor_warp, _ state: ConnectionState) {
    guard !tabletMoved, let key = NSApp.keyWindow as? WineProgramWindow,
      key.connection === state.connection, NSApp.isActive
    else { return }
    let under = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
    guard isHeld(key) || (state.clip == nil && under == key.windowNumber) else { return }
    let local = CGPoint(x: warp.x - key.programFrame.x, y: warp.y - key.programFrame.y)
    let inView = key.hosted.viewPoint(local)
    let screen = key.convertToScreen(
      key.hosted.convert(NSRect(origin: inView, size: .zero), to: nil)
    ).origin
    let quartz = WineHostSpace.wmh(screen)
    CGWarpMouseCursorPosition(CGPoint(x: quartz.x, y: quartz.y))
    CGAssociateMouseAndMouseCursorPosition(1)
  }
}
