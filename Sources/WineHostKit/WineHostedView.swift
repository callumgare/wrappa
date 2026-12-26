import AppKit
import QuartzCore
import WineHostProtocol

/// A program window's content: its picture (the GDI surface, at its frame-ready rect's
/// origin at its own size, over black), its views as layers over it, and the input the
/// person gives it.
///
/// The picture is a canvas the program's content size, placed at the view's top left or,
/// when the program's size isn't the window's (a scaled fullscreen, a Space change), fitted
/// and centred over black; input is mapped back through it.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows"
public final class WineHostedView: NSView {
  weak var programWindow: WineProgramWindow?
  let canvas = CALayer()
  let pictureLayer = CALayer()
  /// The program's views, in the order they were made (later ones above).
  var views: [UInt32: HostedLayer] = [:]
  var viewOrder: [UInt32] = []
  /// The program content size the picture now shown was drawn for.
  var drawnSize: CGSize
  /// The surface the picture shows now, the host's until it's given back.
  var shownSurface: wmh_surface_id = 0
  /// The canvas's place: its scale and its top left in the view.
  private(set) var scale: CGFloat = 1
  private(set) var offset: CGPoint = .zero
  /// What the input method made of the key it was handed, for `ime_key`'s answer.
  var imeRecord: IMERecord?
  var markedText = NSMutableAttributedString()
  var markedSelection = NSRange(location: 0, length: 0)

  override init(frame: NSRect) {
    drawnSize = frame.size
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    layer?.masksToBounds = true
    canvas.anchorPoint = .zero
    canvas.masksToBounds = true
    canvas.backgroundColor = NSColor.black.cgColor
    pictureLayer.anchorPoint = .zero
    pictureLayer.contentsGravity = .topLeft
    canvas.addSublayer(pictureLayer)
    layer?.addSublayer(canvas)
    registerForDraggedTypes([.fileURL, .URL, .string, .tiff, .png])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not from a nib") }

  override public var isFlipped: Bool { true }
  override public var acceptsFirstResponder: Bool { true }
  override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override public var wantsUpdateLayer: Bool { true }

  override public func layout() {
    super.layout()
    layoutPicture()
  }

  /// Places the canvas: at the program's size from the top left when that's the window's,
  /// otherwise the picture fitted and centred.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Fullscreen Spaces" - scaled, and during a Space change
  func layoutPicture() {
    guard let window = programWindow else { return }
    let content = bounds.size
    var size = window.programFrame.size
    if let started = window.transitionStarted, Date().timeIntervalSince(started) < 1 {
      size = drawnSize
    }
    let fits = window.inSpace || window.transitionStarted != nil
    if fits, size.width > 0, size.height > 0, size != content {
      scale = min(content.width / size.width, content.height / size.height)
      offset = CGPoint(
        x: ((content.width - size.width * scale) / 2).rounded(),
        y: ((content.height - size.height * scale) / 2).rounded())
    } else {
      scale = 1
      offset = .zero
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    canvas.bounds = CGRect(origin: .zero, size: size)
    canvas.position = offset
    canvas.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    coverPicture()
    CATransaction.commit()
    window.host?.decidePointer()
  }

  /// A view covering the window hides the picture beneath it: one shown, or hidden less
  /// than 0.25 s ago (Wine hides a view briefly as it resizes it).
  func coverPicture() {
    let whole = CGRect(origin: .zero, size: canvas.bounds.size)
    pictureLayer.isHidden = views.values.contains { view in
      view.frame.contains(whole) && view.counts(at: Date())
    }
  }

  /// Where the picture is in the view.
  var pictureRect: CGRect {
    CGRect(
      x: offset.x, y: offset.y, width: canvas.bounds.width * scale,
      height: canvas.bounds.height * scale)
  }

  /// A point in the view, in the program's content area.
  func programPoint(_ point: CGPoint) -> CGPoint {
    CGPoint(x: (point.x - offset.x) / scale, y: (point.y - offset.y) / scale)
  }

  /// A point of the program's content area, in the view.
  func viewPoint(_ point: CGPoint) -> CGPoint {
    CGPoint(x: point.x * scale + offset.x, y: point.y * scale + offset.y)
  }

  // MARK: Input

  override public func mouseDown(with event: NSEvent) { button(event, pressed: true) }
  override public func mouseUp(with event: NSEvent) { button(event, pressed: false) }
  override public func rightMouseDown(with event: NSEvent) { button(event, pressed: true) }
  override public func rightMouseUp(with event: NSEvent) { button(event, pressed: false) }
  override public func otherMouseDown(with event: NSEvent) { button(event, pressed: true) }
  override public func otherMouseUp(with event: NSEvent) { button(event, pressed: false) }
  override public func mouseMoved(with event: NSEvent) { moved(event) }
  override public func mouseDragged(with event: NSEvent) { moved(event) }
  override public func rightMouseDragged(with event: NSEvent) { moved(event) }
  override public func otherMouseDragged(with event: NSEvent) { moved(event) }

  override public func scrollWheel(with event: NSEvent) {
    guard let window = programWindow else { return }
    var sent = window.host?.event(WMH_EV_MOUSE_SCROLL, for: window, at: event)
    // The plain driver's units: a wheel's line is WHEEL_DELTA (120); a trackpad's points
    // a tenth of that each.
    let perUnit: CGFloat = event.hasPreciseScrollingDeltas ? 12 : 120
    sent?.scroll_x = Double(-event.scrollingDeltaX * perUnit)
    sent?.scroll_y = Double(event.scrollingDeltaY * perUnit)
    if let sent { window.connection.send(sent) }
  }

  override public func keyDown(with event: NSEvent) { key(event, pressed: true) }
  override public func keyUp(with event: NSEvent) { key(event, pressed: false) }

  override public func flagsChanged(with event: NSEvent) {
    guard let flag = Self.modifierFlag[event.keyCode] else { return }
    key(event, pressed: event.modifierFlags.contains(flag))
  }

  /// Which flag each modifier key sets.
  static let modifierFlag: [UInt16: NSEvent.ModifierFlags] = [
    56: .shift, 60: .shift, 59: .control, 62: .control, 58: .option, 61: .option,
    55: .command, 54: .command, 57: .capsLock, 63: .function,
  ]

  private func key(_ event: NSEvent, pressed: Bool) {
    guard let window = programWindow, let host = window.host,
      var sent = host.event(pressed ? WMH_EV_KEY_PRESS : WMH_EV_KEY_RELEASE, for: window, at: event)
    else { return }
    sent.keycode = UInt32(event.keyCode)
    sent.modifiers = Self.modifiers(of: event)
    window.connection.send(sent)
  }

  /// An event's CGEventFlags, their low 32 bits.
  static func modifiers(of event: NSEvent) -> UInt32 {
    let flags = event.cgEvent?.flags.rawValue ?? UInt64(event.modifierFlags.rawValue)
    return UInt32(truncatingIfNeeded: flags)
  }

  private func button(_ event: NSEvent, pressed: Bool) {
    guard let window = programWindow, let host = window.host,
      var sent = host.event(WMH_EV_MOUSE_BUTTON, for: window, at: event)
    else { return }
    sent.button = Int32(event.buttonNumber)
    sent.pressed = pressed ? 1 : 0
    window.connection.send(sent)
  }

  private func moved(_ event: NSEvent) {
    guard let window = programWindow, let host = window.host else { return }
    host.pointerMoved(event, in: window)
    guard var sent = host.event(WMH_EV_MOUSE_MOVED_ABSOLUTE, for: window, at: event) else {
      return
    }
    sent.pressed = NSEvent.pressedMouseButtons != 0 ? 1 : 0
    window.connection.send(sent)
  }

  override public func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }

  override public func mouseEntered(with event: NSEvent) { programWindow?.host?.decidePointer() }
  override public func mouseExited(with event: NSEvent) { programWindow?.host?.decidePointer() }
}

/// One of a program's views: a layer over the window's picture, showing its surfaces or a
/// Core Animation context's layer tree.
final class HostedLayer {
  let container = CALayer()
  let contents = CALayer()
  var frame: CGRect = .zero
  var hidden = true
  var hiddenAt: Date?
  var shownSurface: wmh_surface_id = 0
  /// Its last picture was drawn bottom-up.
  var flipped = false
  var layerTree: CALayer?

  init() {
    container.anchorPoint = .zero
    container.masksToBounds = true
    container.isHidden = true
    contents.contentsGravity = .resize
    container.addSublayer(contents)
  }

  /// The picture filling the container, flipped when it's drawn bottom-up, as OpenGL draws.
  /// Flipped about its centre: about its origin, the flip would move it out of the
  /// container, which clips it (docs/internals/wine.md § "The windows").
  func fill(flipped: Bool) {
    let size = container.bounds.size
    contents.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    contents.setAffineTransform(flipped ? CGAffineTransform(scaleX: 1, y: -1) : .identity)
    contents.bounds = CGRect(origin: .zero, size: size)
    contents.position = CGPoint(x: size.width / 2, y: size.height / 2)
  }

  /// Whether it counts as covering what's beneath it.
  func counts(at now: Date) -> Bool {
    !hidden || hiddenAt.map { now.timeIntervalSince($0) < 0.25 } ?? false
  }
}

/// What an input method did with one key: its texts in order, and whether it took it.
struct IMERecord {
  var texts: [(complete: Bool, text: String, selection: NSRange)] = []
  var commanded = false
}
