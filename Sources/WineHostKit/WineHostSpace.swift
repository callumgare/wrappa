import AppKit
import CoreGraphics
import WineHostProtocol

/// The protocol's space and Cocoa's: the protocol's origin is the top left of the primary
/// display, y down, in points (Wine's RetinaMode isn't supported); Cocoa's is the bottom
/// left of the primary display, y up. The host's space starts at the screen's top, with no
/// strip hidden above a notch.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "What the host leaves to its caller" - the notch strip
@MainActor
enum WineHostSpace {
  /// The primary display's height, which flips one space into the other.
  static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

  static func cocoa(_ rect: wmh_rect) -> NSRect {
    NSRect(
      x: rect.x, y: primaryHeight - rect.y - rect.height, width: rect.width, height: rect.height)
  }

  static func wmh(_ rect: NSRect) -> wmh_rect {
    wmh_rect(
      x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
  }

  static func wmh(_ point: NSPoint) -> (x: Double, y: Double) {
    (point.x, primaryHeight - point.y)
  }

  /// `displays_get`'s answer: the Mac's displays in the protocol's space, the primary first
  /// at the origin, each one's work area its part outside the menu bar and the Dock.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - the displays
  static func displays() -> wmh_reply_displays {
    var reply = wmh_reply_displays()
    let screens = Array(NSScreen.screens.prefix(Int(WMH_DISPLAYS_MAX)))
    reply.count = UInt32(screens.count)
    withUnsafeMutableBytes(of: &reply.displays) { bytes in
      let displays = bytes.bindMemory(to: wmh_display.self)
      for (index, screen) in screens.enumerated() {
        let scale = screen.backingScaleFactor
        displays[index] = wmh_display(
          frame: wmh(screen.frame), work_area: wmh(screen.visibleFrame),
          pixels_wide: UInt32(screen.frame.width * scale),
          pixels_high: UInt32(screen.frame.height * scale))
      }
    }
    return reply
  }

  /// The screen most of `rect` (Cocoa's) is on.
  static func screen(for rect: NSRect) -> NSScreen? {
    NSScreen.screens.max { area(rect.intersection($0.frame)) < area(rect.intersection($1.frame)) }
  }

  /// How much of `rect` (Cocoa's) is on some screen, 0 to 1.
  static func shownFraction(of rect: NSRect) -> CGFloat {
    guard area(rect) > 0 else { return 0 }
    let shown = NSScreen.screens.map { area(rect.intersection($0.frame)) }.reduce(0, +)
    return min(1, shown / area(rect))
  }

  static func area(_ rect: NSRect) -> CGFloat {
    rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
  }

  /// Whether a display is online: one unplugged is missing from `CGGetOnlineDisplayList`,
  /// though `CGDisplayIsOnline` asked of it still says yes.
  static func isOnline(_ display: CGDirectDisplayID) -> Bool {
    var count: UInt32 = 0
    CGGetOnlineDisplayList(0, nil, &count)
    var list = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetOnlineDisplayList(count, &list, &count)
    return list.prefix(Int(count)).contains(display)
  }
}

extension NSScreen {
  /// The display it shows.
  var displayID: CGDirectDisplayID? {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
  }
}

extension wmh_rect {
  var size: CGSize { CGSize(width: width, height: height) }
}
