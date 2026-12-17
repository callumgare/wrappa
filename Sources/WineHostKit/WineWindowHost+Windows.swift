import AppKit
import WineHostProtocol

// A program's windows: made, shown, ordered, focused and closed as the program says
// (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows").
extension WineWindowHost {
  /// Handles a window message; whether it was one.
  func handleWindow(_ message: WineDriverMessage, _ state: ConnectionState) -> Bool {
    let connection = state.connection
    switch message {
    case .windowCreate(let created): create(created, connection)
    case .windowDestroy(let ref): window(ref.window, of: connection).map(destroy)
    case .windowFeatures(let flags):
      window(flags.window, of: connection).map { setFeatures($0, flags.flags) }
    case .windowState(let flags):
      window(flags.window, of: connection).map { setState($0, flags.flags) }
    case .windowTitle(let id, let title):
      window(id, of: connection).map {
        $0.programTitle = title
        $0.title = title
      }
    case .windowOrder(let order): window(order.window, of: connection).map { self.order($0, order) }
    case .windowHide(let ref): window(ref.window, of: connection).map(hide)
    case .windowFrame(let frame):
      window(frame.window, of: connection).map { setFrame($0, frame.frame) }
    case .windowParent(let parent):
      window(parent.window, of: connection).map { setOwner($0, parent.parent) }
    case .windowFocus(let ref): window(ref.window, of: connection).map { focus($0, ref.reserved) }
    case .windowMinMax(let limits):
      window(limits.window, of: connection).map { setLimits($0, limits) }
    case .focusRejected: break
    default: return false
    }
    return true
  }

  private func setFeatures(_ window: WineProgramWindow, _ features: UInt32) {
    window.apply(features: features)
    // A title bar given ends a Space kept through a display change.
    if window.keptThroughDisplayChange, window.isTitled {
      window.keptThroughDisplayChange = false
      considerCovering(window)
    }
  }

  private func setOwner(_ window: WineProgramWindow, _ owner: wmh_window_id) {
    window.owner = owner
    window.updateSpaceOffer()
    arrangeOwned(of: window.connection)
  }

  private func create(_ created: wmh_window_create, _ connection: WineHostConnection) {
    let window = WineProgramWindow(
      connection: connection, windowID: created.window, created: created, host: self)
    window.delegate = windowDelegate
    windows[WindowKey(connection: ObjectIdentifier(connection), id: created.window)] = window
  }

  func destroy(_ window: WineProgramWindow) {
    windows.removeValue(
      forKey: WindowKey(connection: ObjectIdentifier(window.connection), id: window.windowID))
    if let state = state(of: window) { dropPictures(of: window, state) }
    window.delegate = nil
    window.parent?.removeChildWindow(window)
    if window.inSpace || window.styleMask.contains(.fullScreen) { window.orderOut(nil) }
    window.close()
    updatePresentation()
  }

  private func setState(_ window: WineProgramWindow, _ new: UInt32) {
    let wasMinimized = window.isMiniaturized
    window.apply(state: new)
    if new & WMH_WS_MINIMIZED_VALID != 0 {
      if new & WMH_WS_MINIMIZED != 0, !wasMinimized, window.shown {
        window.minimizeAgreed = true
        window.miniaturize(nil)
      } else if new & WMH_WS_MINIMIZED == 0, wasMinimized {
        window.deminiaturize(nil)
      }
    }
    arrangeOwned(of: window.connection)
  }

  private func order(_ window: WineProgramWindow, _ order: wmh_window_order) {
    show(window, activate: order.activate != 0)
    guard window.shown else { return }
    if order.relative != 0, let other = self.window(order.relative, of: window.connection),
      other.isVisible
    {
      window.order(
        order.position == WMH_ORDER_BELOW ? .below : .above, relativeTo: other.windowNumber)
    } else {
      window.orderFront(nil)
    }
    arrangeOwned(of: window.connection)
  }

  /// Shows a window: one without a title bar mostly off the screen waits up to 0.25 s for
  /// its program to move it; the first window a program shows makes the app active and
  /// takes key, or the first clicks and keys are lost.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a window mostly off the screen
  func show(_ window: WineProgramWindow, activate: Bool) {
    guard !window.shown else {
      if activate { NSApp.activate() }
      return
    }
    let offScreen = WineHostSpace.shownFraction(of: window.frame) < 0.5
    if !window.isTitled, offScreen, !window.showPending {
      window.showPending = true
      window.focusPending = window.focusPending || activate
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak window] in
        guard let self, let window, window.showPending else { return }
        self.reveal(window, activate: window.focusPending)
      }
      return
    }
    if window.showPending { return }
    reveal(window, activate: activate)
  }

  func reveal(_ window: WineProgramWindow, activate: Bool) {
    window.showPending = false
    window.shown = true
    let first = !windows(of: window.connection).contains { $0 !== window && $0.shown }
    window.orderFront(nil)
    if (activate || first || window.focusPending) && window.canBecomeKey {
      window.focusPending = false
      NSApp.activate()
      focus(window, WMH_FOCUS_ACTIVATE)
    }
    log(
      "[WineHost] \(window.connection.exeName) window \(window.windowID) shown at \(window.frame)")
    onWindowShown?(window)
    arrangeOwned(of: window.connection)
    considerCovering(window)
    updatePresentation()
  }

  func hide(_ window: WineProgramWindow) {
    window.showPending = false
    guard window.shown else { return }
    window.shown = false
    if window.inSpace {
      // A window hidden first closes in its Space.
      log("[WineHost] window \(window.windowID) closes in its Space")
      window.coveringSpace = false
      window.inSpace = false
    }
    window.parent?.removeChildWindow(window)
    window.orderOut(nil)
    updatePresentation()
    decidePointer()
  }

  private func setFrame(_ window: WineProgramWindow, _ frame: wmh_rect) {
    window.setProgramFrame(frame)
    if window.showPending, WineHostSpace.shownFraction(of: WineHostSpace.cocoa(frame)) >= 0.5 {
      reveal(window, activate: window.focusPending)
    }
    considerCovering(window)
    decidePointer()
  }

  private func setLimits(_ window: WineProgramWindow, _ limits: wmh_window_min_max) {
    let none = CGFloat.greatestFiniteMagnitude
    window.contentMinSize = NSSize(width: limits.min_width, height: limits.min_height)
    window.contentMaxSize = NSSize(
      width: limits.max_width > 0 ? limits.max_width : none,
      height: limits.max_height > 0 ? limits.max_height : none)
  }

  /// Makes a window key for the program, which isn't told back as focus; with
  /// `WMH_FOCUS_ACTIVATE` the app comes forward too, as the plain driver decides.
  func focus(_ window: WineProgramWindow, _ flags: UInt32) {
    guard window.shown else {
      window.focusPending = true
      return
    }
    if flags & WMH_FOCUS_ACTIVATE != 0 { NSApp.activate() }
    window.focusingForProgram = true
    window.makeKeyAndOrderFront(nil)
    DispatchQueue.main.async { window.focusingForProgram = false }
  }

  /// A window the program owns is an AppKit child of its owner while both are shown and
  /// both are topmost or neither is.
  func arrangeOwned(of connection: WineHostConnection) {
    for window in windows(of: connection) {
      let owner = window.owner == 0 ? nil : self.window(window.owner, of: connection)
      let belongs =
        owner.map {
          window.shown && $0.shown
            && $0.isIn(WMH_WS_FLOATING) == window.isIn(WMH_WS_FLOATING)
        } ?? false
      if belongs, let owner, window.parent !== owner {
        window.parent?.removeChildWindow(window)
        owner.addChildWindow(window, ordered: .above)
      } else if !belongs, let parent = window.parent {
        parent.removeChildWindow(window)
      }
    }
  }

  // MARK: Closing

  /// Asks the person before closing a program's window, as Second Chance does for a game,
  /// which saves only from its own menu: "Quit (the game)?", Cancel the default and a
  /// destructive Quit, which closes it.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The close button"
  public func askToQuit(_ window: WineProgramWindow, name: String) {
    let alert = NSAlert()
    alert.messageText = "Quit \(name)?"
    alert.informativeText =
      "Anything you haven't saved from \(name)'s own menu will be lost."
    let quit = alert.addButton(withTitle: "Quit")
    quit.hasDestructiveAction = true
    quit.keyEquivalent = ""
    let cancel = alert.addButton(withTitle: "Cancel")
    cancel.keyEquivalent = "\r"
    sheetTakingKey = true
    alert.beginSheetModal(for: window) { [weak self, weak window] response in
      MainActor.assumeIsolated {
        self?.sheetTakingKey = false
        if response == .alertFirstButtonReturn, let window { self?.close(window) }
      }
    }
  }

  /// Closes a window as Windows would: the program's `WM_CLOSE`, which it answers as it
  /// always has.
  public func close(_ window: WineProgramWindow) {
    ask(WMH_EV_WINDOW_CLOSE_REQUESTED, of: window)
  }

  /// The red button or ⌘W: a dialog (owned by a bigger window that's shown) closes at
  /// once; any other window is the caller's to answer.
  func closeRequested(_ window: WineProgramWindow) {
    if let owner = self.window(window.owner, of: window.connection), owner.shown,
      owner.frame.area > window.frame.area
    {
      return close(window)
    }
    if let onCloseRequested { onCloseRequested(window) } else { close(window) }
  }

  // MARK: Focus

  func becameKey(_ window: WineProgramWindow) {
    if !window.focusingForProgram, let sent = event(WMH_EV_WINDOW_GOT_FOCUS, for: window) {
      window.connection.send(sent)
    }
    decidePointer()
  }

  /// A window that stops being key tells the program it lost focus, once the window
  /// taking key has it: not when the program is focusing another of its own, or a sheet
  /// of the app's takes key.
  func resignedKey(_ window: WineProgramWindow) {
    DispatchQueue.main.async { [weak self, weak window] in
      guard let self, let window, NSApp.keyWindow !== window else { return }
      if self.sheetTakingKey || window.attachedSheet != nil { return }
      if let next = NSApp.keyWindow as? WineProgramWindow, next.connection === window.connection,
        next.focusingForProgram
      {
        return
      }
      if let sent = self.event(WMH_EV_WINDOW_LOST_FOCUS, for: window) {
        window.connection.send(sent)
      }
      self.decidePointer()
    }
  }
}
