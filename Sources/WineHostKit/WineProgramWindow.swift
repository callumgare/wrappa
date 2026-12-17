import AppKit
import WineHostProtocol

/// One of a program's windows, shown as the app's own.
///
/// AppKit never places it: a frame the driver sets is taken as it is. Its minimise, zoom
/// and close ask the program, which answers with its window state.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows"
public final class WineProgramWindow: NSWindow {
  /// The program's process.
  public let connection: WineHostConnection
  /// The window's id on its connection.
  public let windowID: wmh_window_id
  /// What the program gave it (`WMH_WF_*`).
  public internal(set) var features: UInt32 = 0
  /// Its state as the program last said (`WMH_WS_*`).
  public internal(set) var state: UInt32 = 0
  /// Its content area as the program last set it, in the protocol's space.
  public internal(set) var programFrame: wmh_rect
  /// The window that owns it, 0 for none.
  public internal(set) var owner: wmh_window_id = 0
  /// Its title as the program set it.
  public internal(set) var programTitle = ""

  weak var host: WineWindowHost?
  let hosted: WineHostedView
  /// Applying a frame the program set, which isn't sent back.
  var settingFrame = false
  /// The program asked for the key change under way, which isn't told back to it.
  var focusingForProgram = false
  /// The program agreed to minimise it: AppKit may now.
  var minimizeAgreed = false
  /// In a fullscreen Space, and why.
  var inSpace = false
  var coveringSpace = false
  var keptThroughDisplayChange = false
  /// Moving into or out of a Space, since when.
  var transitionStarted: Date?
  /// The program's frame from before a Space, which leaving it goes back to.
  var frameBeforeSpace: wmh_rect?
  /// Shown, or waiting to be (a window off the screen, for its program to move it).
  var shown = false
  var showPending = false
  var focusPending = false
  /// When the program last drew in it.
  var lastDrawn: Date?
  /// The person's live resize the program was told of, and the edges it drags.
  var resizing: Resizing?

  struct Resizing {
    let fromLeft: Bool
    let fromTop: Bool
  }

  init(
    connection: WineHostConnection, windowID: wmh_window_id, created: wmh_window_create,
    host: WineWindowHost
  ) {
    self.connection = connection
    self.windowID = windowID
    self.programFrame = created.frame
    self.owner = created.owner
    self.host = host
    self.hosted = WineHostedView(frame: NSRect(origin: .zero, size: created.frame.size))
    super.init(
      contentRect: WineHostSpace.cocoa(created.frame),
      styleMask: Self.styleMask(created.features), backing: .buffered, defer: false)
    hosted.programWindow = self
    isReleasedWhenClosed = false
    contentView = hosted
    acceptsMouseMovedEvents = true
    backgroundColor = .black
    animationBehavior = .none
    tabbingMode = .disallowed
    apply(features: created.features)
    apply(state: created.state)
  }

  /// The style for a program's features: a title bar has every traffic light, the ones
  /// the program lacks greyed; the person may resize it only when the program lets them (a
  /// sizing border, or a maximise box), as the plain driver decides.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - resizable only when the program says
  static func styleMask(_ features: UInt32) -> NSWindow.StyleMask {
    guard features & WMH_WF_TITLE_BAR != 0 else { return [.borderless] }
    let resizable = features & (WMH_WF_RESIZABLE | WMH_WF_MAXIMIZE_BUTTON) != 0
    let mask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
    return resizable ? mask.union(.resizable) : mask
  }

  var has: (UInt32) -> Bool { { [features] in features & $0 != 0 } }
  var isIn: (UInt32) -> Bool { { [state] in state & $0 != 0 } }
  var isTitled: Bool { has(WMH_WF_TITLE_BAR) }
  var isResizableByProgram: Bool { has(WMH_WF_RESIZABLE) }
  var isDisabled: Bool { isIn(WMH_WS_DISABLED) }
  var isMaximized: Bool { isIn(WMH_WS_MAXIMIZED) }

  func apply(features new: UInt32) {
    features = new
    // In a Space, or on the way, AppKit owns the style: it's put right on the way out.
    if !inSpace, transitionStarted == nil {
      let mask = Self.styleMask(new)
      if styleMask != mask {
        settingFrame = true
        let content = contentRect(forFrameRect: frame)
        styleMask = mask
        setFrame(frameRect(forContentRect: content), display: false)
        settingFrame = false
      }
    }
    hasShadow = has(WMH_WF_SHADOW) || isTitled
    standardWindowButton(.closeButton)?.isEnabled = has(WMH_WF_CLOSE_BUTTON)
    standardWindowButton(.miniaturizeButton)?.isEnabled = has(WMH_WF_MINIMIZE_BUTTON)
    standardWindowButton(.zoomButton)?.isEnabled = has(WMH_WF_MAXIMIZE_BUTTON) || offersSpace
    updateSpaceOffer()
  }

  func apply(state new: UInt32) {
    state = new
    level = isIn(WMH_WS_FLOATING) ? .floating : .normal
    updateSpaceOffer()
  }

  /// Whether the person may put it in a fullscreen Space: a window with a title bar the
  /// program doesn't own, not maximised or disabled.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Fullscreen Spaces"
  var offersSpace: Bool {
    isTitled && owner == 0 && !isMaximized && !isDisabled
  }

  func updateSpaceOffer() {
    if offersSpace || coveringSpace || inSpace {
      collectionBehavior.insert(.fullScreenPrimary)
      collectionBehavior.remove(.fullScreenNone)
    } else {
      collectionBehavior.remove(.fullScreenPrimary)
      collectionBehavior.insert(.fullScreenNone)
    }
  }

  // MARK: AppKit's say

  /// AppKit never places a program's window.
  override public func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }

  /// A disabled window, or one the program keeps out of the foreground, takes neither key
  /// nor main unless the program focuses it.
  override public var canBecomeKey: Bool {
    focusingForProgram || !(isDisabled || isIn(WMH_WS_NO_FOREGROUND))
  }

  override public var canBecomeMain: Bool { canBecomeKey && owner == 0 }

  /// The person's minimise asks the program; AppKit minimises once it agrees.
  override public func miniaturize(_ sender: Any?) {
    if minimizeAgreed || coveringSpace {
      minimizeAgreed = false
      super.miniaturize(sender)
    } else {
      host?.ask(WMH_EV_WINDOW_MINIMIZE_REQUESTED, of: self)
    }
  }

  /// The person's zoom asks the program to maximise, or to restore a maximised window.
  override public func zoom(_ sender: Any?) {
    guard has(WMH_WF_MAXIMIZE_BUTTON) else {
      if offersSpace { toggleFullScreen(sender) }
      return
    }
    host?.ask(
      isMaximized ? WMH_EV_WINDOW_RESTORE_REQUESTED : WMH_EV_WINDOW_MAXIMIZE_REQUESTED, of: self)
  }

  /// ⌃⌘F and the Window menu, on a key window too small to show anything, act on the
  /// program's biggest window shown instead.
  override public func toggleFullScreen(_ sender: Any?) {
    if let standIn = host?.standIn(for: self), standIn !== self {
      return standIn.toggleFullScreen(sender)
    }
    super.toggleFullScreen(sender)
  }

  /// The program's whole frame, its content area, applied without being sent back.
  func setProgramFrame(_ rect: wmh_rect) {
    programFrame = rect
    guard !inSpace, transitionStarted == nil else { return hosted.layoutPicture() }
    settingFrame = true
    setFrame(frameRect(forContentRect: WineHostSpace.cocoa(rect)), display: true)
    settingFrame = false
    hosted.layoutPicture()
  }
}
