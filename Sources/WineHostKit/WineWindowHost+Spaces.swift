import AppKit
import WineHostProtocol

/// What AppKit tells the host of a program's windows: moves and resizes, key, minimising,
/// fullscreen Spaces and closing.
@MainActor
final class WineWindowDelegate: NSObject, NSWindowDelegate {
  weak var host: WineWindowHost?

  init(host: WineWindowHost) { self.host = host }

  private func program(_ notification: Notification) -> WineProgramWindow? {
    notification.object as? WineProgramWindow
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if let window = sender as? WineProgramWindow { host?.closeRequested(window) }
    return false
  }

  func windowDidBecomeKey(_ notification: Notification) {
    program(notification).map { host?.becameKey($0) }
  }

  func windowDidResignKey(_ notification: Notification) {
    program(notification).map { host?.resignedKey($0) }
  }

  func windowDidMove(_ notification: Notification) {
    program(notification).map { host?.frameChangedByAppKit($0) }
  }

  func windowDidResize(_ notification: Notification) {
    program(notification).map { host?.frameChangedByAppKit($0) }
  }

  func windowWillStartLiveResize(_ notification: Notification) {
    program(notification).map { host?.liveResizeStarts($0) }
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    guard let window = sender as? WineProgramWindow, let host else { return frameSize }
    return host.resizeSize(window, proposed: frameSize)
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    program(notification).map { host?.liveResizeEnds($0) }
  }

  /// After the person restores a minimised window, its frame goes to Wine even unchanged.
  func windowDidDeminiaturize(_ notification: Notification) {
    guard let window = program(notification), let host else { return }
    host.ask(WMH_EV_WINDOW_DID_UNMINIMIZE, of: window)
    host.tellFrame(of: window, WineHostSpace.wmh(window.contentRect(forFrameRect: window.frame)))
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    program(notification).map { host?.spaceChangeBegins($0, entering: true) }
  }

  func windowDidEnterFullScreen(_ notification: Notification) {
    program(notification).map { host?.enteredSpace($0) }
  }

  func windowWillExitFullScreen(_ notification: Notification) {
    program(notification).map { host?.spaceChangeBegins($0, entering: false) }
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    program(notification).map { host?.leftSpace($0) }
  }

  func windowDidChangeScreen(_ notification: Notification) {
    program(notification).map { host?.keepFullScreenOnScreen($0) }
  }
}

// Fullscreen Spaces, and a display unplugged
// (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Fullscreen Spaces", § "A display unplugged").
extension WineWindowHost {
  /// A move or resize AppKit made: sent to the program, unless it's a frame the program
  /// set, a Space's, or the move into or out of one, which isn't the person resizing it.
  func frameChangedByAppKit(_ window: WineProgramWindow) {
    defer { window.hosted.layoutPicture() }
    guard !window.settingFrame, window.transitionStarted == nil, !window.inSpace,
      !window.isMiniaturized, window.shown
    else { return }
    let frame = WineHostSpace.wmh(window.contentRect(forFrameRect: window.frame))
    let flags: UInt32 = window.inLiveResize ? WMH_FRAME_IN_RESIZE : 0
    tellFrame(of: window, frame, flags: flags)
  }

  func spaceChangeBegins(_ window: WineProgramWindow, entering: Bool) {
    window.transitionStarted = Date()
    if entering {
      window.frameBeforeSpace = window.programFrame
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { [weak window] in
      window?.hosted.layoutPicture()
    }
  }

  /// In its Space: a window the program lets resize is told the screen's frame, as
  /// fullscreen; one it doesn't, or one that covered the screen itself, keeps its size,
  /// scaled.
  func enteredSpace(_ window: WineProgramWindow) {
    window.transitionStarted = nil
    window.inSpace = true
    if !window.coveringSpace, window.isResizableByProgram, let screen = window.screen {
      tellFrame(of: window, WineHostSpace.wmh(screen.frame), flags: WMH_FRAME_FULLSCREEN)
    }
    window.hosted.layoutPicture()
    decidePointer()
  }

  /// Out of its Space: a resizable window gets its frame from before back, as the program's;
  /// any other goes back to the program's latest.
  func leftSpace(_ window: WineProgramWindow) {
    window.transitionStarted = nil
    window.inSpace = false
    window.keptThroughDisplayChange = false
    let wasCovering = window.coveringSpace
    if wasCovering {
      window.coveringSpace = false
      window.titlebarAppearsTransparent = false
      window.titleVisibility = .visible
      window.settingFrame = true
      window.styleMask = WineProgramWindow.styleMask(window.features)
      window.settingFrame = false
    }
    // Features that came while it was in its Space take effect now.
    window.apply(features: window.features)
    if !wasCovering, window.isResizableByProgram, let before = window.frameBeforeSpace,
      window.isTitled
    {
      tellFrame(of: window, before)
    }
    window.frameBeforeSpace = nil
    window.setProgramFrame(window.programFrame)
    decidePointer()
  }

  // MARK: A program that makes itself fullscreen

  /// Whether a window covers the main screen without a title bar, unowned and shown.
  func covers(_ window: WineProgramWindow) -> Bool {
    guard window.owner == 0, !window.isTitled, window.shown,
      let main = NSScreen.screens.first
    else { return false }
    return WineHostSpace.cocoa(window.programFrame).contains(main.frame)
  }

  /// Takes a window that covers the screen into a Space once it's drawn in, and out once it
  /// no longer covers it and has drawn again (or half a second has passed).
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Fullscreen Spaces" - a program that makes itself fullscreen
  func considerCovering(_ window: WineProgramWindow) {
    guard takesCoveringWindowsToSpaces else { return updatePresentation() }
    if !window.inSpace, window.transitionStarted == nil, covers(window), window.lastDrawn != nil {
      log("[WineHost] window \(window.windowID) covers the screen: into a fullscreen Space")
      window.coveringSpace = true
      window.settingFrame = true
      window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.settingFrame = false
      window.updateSpaceOffer()
      window.toggleFullScreen(nil)
    } else if window.coveringSpace, window.inSpace, !covers(window),
      !window.keptThroughDisplayChange
    {
      let asked = Date()
      let leave: @MainActor () -> Void = { [weak window] in
        guard let window, window.coveringSpace, window.inSpace, !self.covers(window) else { return }
        window.toggleFullScreen(nil)
      }
      if let drawn = window.lastDrawn, drawn > asked {
        leave()
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated(leave) }
      }
    }
  }

  /// With covering windows kept out of Spaces, the menu bar and the Dock are hidden while
  /// such a window is shown and the app is active, as the plain driver hides them.
  func updatePresentation() {
    guard !takesCoveringWindowsToSpaces else { return }
    let covering = NSApp.isActive && windows.values.contains { covers($0) }
    let wanted: NSApplication.PresentationOptions = covering ? [.hideDock, .hideMenuBar] : []
    if NSApp.presentationOptions != wanted { NSApp.presentationOptions = wanted }
  }

  // MARK: The displays changing

  /// The displays changed: a process that asked is told; a Space whose display went stays
  /// fullscreen where macOS moved it, its program's later frames scaled into it; AppKit's
  /// stale overlay is ordered out; a refitted Space tells Wine its new frame.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A display unplugged"
  func displaysChanged() {
    for state in states.values where state.askedForDisplays {
      if let sent = event(WMH_EV_DISPLAYS_CHANGED, for: nil) { state.connection.send(sent) }
    }
    for window in windows.values where window.inSpace {
      if let before = window.frameBeforeSpace,
        let display = WineHostSpace.screen(for: WineHostSpace.cocoa(before))?.displayID,
        !WineHostSpace.isOnline(display)
      {
        log("[WineHost] window \(window.windowID): its Space's display went")
        window.keptThroughDisplayChange = true
      }
      keepFullScreenOnScreen(window)
    }
    orderOutStaleOverlays()
    decidePointer()
  }

  /// A window in a Space that's off its screen is put back over it; one AppKit refitted
  /// tells Wine its new frame as fullscreen, as on the way in.
  func keepFullScreenOnScreen(_ window: WineProgramWindow) {
    guard window.inSpace, let screen = window.screen ?? NSScreen.screens.first else { return }
    if window.frame != screen.frame {
      window.settingFrame = true
      window.setFrame(screen.frame, display: true)
      window.settingFrame = false
    }
    if !window.coveringSpace, window.isResizableByProgram, !window.keptThroughDisplayChange,
      WineHostSpace.cocoa(window.programFrame) != screen.frame
    {
      tellFrame(of: window, WineHostSpace.wmh(screen.frame), flags: WMH_FRAME_FULLSCREEN)
    }
    window.hosted.layoutPicture()
    orderOutStaleOverlays()
  }

  /// AppKit's overlay for a Space, left where the display that went had it, goes on
  /// showing a blurred picture of the program in front of its window.
  func orderOutStaleOverlays() {
    for overlay in NSApp.windows
    where String(describing: type(of: overlay)).contains("FullScreenTileOverlayWindow")
      && overlay.isVisible
      && !NSScreen.screens.contains(where: { $0.frame == overlay.frame })
    {
      overlay.orderOut(nil)
    }
  }
}
