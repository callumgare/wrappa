import AppKit
import WineHostProtocol

// The person resizing a program's window: the program's WM_ENTERSIZEMOVE to its end, each
// step asked of it, and a maximised window restored first
// (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a live resize).
extension WineWindowHost {
  /// The person starts resizing a window: a maximised one asks the program to restore it,
  /// keeping the frame it has (`WINDOW_RESTORE_REQUESTED`, flags 1); any other starts the
  /// program's size-move loop (`QUERY_RESIZE_START`), the edges being dragged taken from
  /// where the pointer is.
  func liveResizeStarts(_ window: WineProgramWindow) {
    guard window.transitionStarted == nil, !window.inSpace else { return }
    if window.isMaximized {
      window.resizing = nil
      ask(WMH_EV_WINDOW_RESTORE_REQUESTED, of: window, flags: 1, frame: contentFrame(of: window))
      return
    }
    let pointer = NSEvent.mouseLocation
    window.resizing = WineProgramWindow.Resizing(
      fromLeft: pointer.x < window.frame.midX, fromTop: pointer.y > window.frame.midY)
    ask(WMH_EV_QUERY_RESIZE_START, of: window)
  }

  /// The person stops resizing it: the size-move loop the host started ends
  /// (`WINDOW_RESIZE_ENDED`).
  func liveResizeEnds(_ window: WineProgramWindow) {
    guard window.resizing != nil else { return }
    window.resizing = nil
    ask(WMH_EV_WINDOW_RESIZE_ENDED, of: window)
  }

  /// The size AppKit may resize a window to, at a step of the person's live resize: asked
  /// of the program (`QUERY_RESIZE_SIZE`, its `WM_SIZING`), which may keep a minimum size or
  /// a shape, waiting up to 0.1 s for its answer, the proposed size kept without one. A
  /// connection that lets one go unanswered isn't asked again, as in Second Chance.
  func resizeSize(_ window: WineProgramWindow, proposed size: NSSize) -> NSSize {
    guard let resizing = window.resizing, !window.isMaximized, !window.settingFrame,
      window.transitionStarted == nil, !window.inSpace,
      let state = state(of: window), !state.leavesResizeSizeUnanswered
    else { return size }
    let current = window.frame
    let horizontal = size.width != current.width
    let vertical = size.height != current.height
    guard horizontal || vertical else { return size }
    let proposed = NSRect(
      x: horizontal && resizing.fromLeft ? current.maxX - size.width : current.minX,
      y: vertical && !resizing.fromTop ? current.maxY - size.height : current.minY,
      width: size.width, height: size.height)
    guard var sent = event(WMH_EV_QUERY_RESIZE_SIZE, for: window) else { return size }
    sent.frame = WineHostSpace.wmh(window.contentRect(forFrameRect: proposed))
    sent.flags = Self.edge(
      left: horizontal && resizing.fromLeft, right: horizontal && !resizing.fromLeft,
      top: vertical && resizing.fromTop, bottom: vertical && !resizing.fromTop)
    let serial = window.connection.nextSerial()
    guard window.connection.send(sent, serial: serial) else { return size }
    guard
      case .resizeSize(let frame) = window.connection.answer(
        to: serial, within: .milliseconds(100))
    else {
      log("[WineHost] \(window.connection.exeName) didn't answer a resize: not asked again")
      state.leavesResizeSizeUnanswered = true
      return size
    }
    return window.frameRect(forContentRect: WineHostSpace.cocoa(frame)).size
  }

  /// The edge being dragged, as `WM_SIZING`'s `WMSZ_*`.
  static func edge(left: Bool, right: Bool, top: Bool, bottom: Bool) -> UInt32 {
    let across: UInt32 = left ? WMH_WMSZ_LEFT : right ? WMH_WMSZ_RIGHT : 0
    if top { return WMH_WMSZ_TOP + across }
    if bottom { return WMH_WMSZ_BOTTOM + across }
    return across
  }

  /// A window's content area now, in the protocol's space.
  func contentFrame(of window: WineProgramWindow) -> wmh_rect {
    WineHostSpace.wmh(window.contentRect(forFrameRect: window.frame))
  }
}
