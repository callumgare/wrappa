import CoreGraphics
import Darwin
import Foundation

/// One window on screen, as the window server lists it: its owner, its layer and its
/// number. No permission is needed to read these (Screen Recording only adds titles):
/// docs/implementation-notes.md § "The launcher's windows".
package struct ScreenWindow: Sendable, Equatable {
  package var owner: pid_t
  /// 0 for an ordinary window; menus, the Dock and panels above are on others.
  package var layer: Int
  package var number: UInt32
  /// Its size in points.
  package var width: Double
  package var height: Double
  /// How opaque it is, 0 wholly transparent to 1.
  package var alpha: Double

  package init(
    owner: pid_t, layer: Int = 0, number: UInt32 = 0, width: Double = 640, height: Double = 480,
    alpha: Double = 1
  ) {
    self.owner = owner
    self.layer = layer
    self.number = number
    self.width = width
    self.height = height
    self.alpha = alpha
  }

  /// Whether it counts as one of the launch's windows: an ordinary window, at least 2
  /// points wide and 2 high, and not wholly transparent, so a program's hidden or 1×1
  /// window (Wine's own) never closes the loading window
  /// (docs/app-runtime.md § "Launching", step 4 - exactly).
  package var counts: Bool {
    layer == 0 && width >= 2 && height >= 2 && alpha > 0
  }
}

/// Where the windows on screen are read from: the window server, or a list a test gives.
package protocol WindowSource: Sendable {
  /// The windows on screen now, front to back.
  func onScreen() -> [ScreenWindow]
}

/// The window server's list, `CGWindowListCopyWindowInfo` with `.optionOnScreenOnly` and
/// `.excludeDesktopElements`. It needs a login's window server, so a launcher run
/// headless never reads it.
package struct WindowServerWindows: WindowSource {
  package init() {}

  package func onScreen() -> [ScreenWindow] {
    guard
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return [] }
    return windows.compactMap { window in
      guard let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else {
        return nil
      }
      let bounds = window[kCGWindowBounds as String] as? [String: Any]
      return ScreenWindow(
        owner: owner, layer: (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
        number: (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0,
        width: (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0,
        height: (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0,
        alpha: (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1)
    }
  }
}

/// The launch's windows on screen: ordinary windows (layer 0, at least 2×2 points, not
/// wholly transparent) whose owner is one of the launch's processes (docs/app-runtime.md § "Launching", step 4; § "The Dock"). It's
/// read every 100 ms while the loading window waits, so whether an owner is the launch's
/// is worked out once for each process (its pid and when it started), from that process
/// and its parents alone, never the whole process table: a process is the launch's, or
/// not, from when it starts.
package struct LaunchWindows: Sendable {
  private let source: any WindowSource
  private let started: @Sendable (pid_t) -> Double?
  private var known: [pid_t: Known] = [:]

  private struct Known {
    var started: Double?
    var member: Bool
  }

  /// The launch's windows from `source`, `started` saying when a process started (nil if
  /// it's gone, or isn't this account's).
  package init(
    source: any WindowSource,
    started: @escaping @Sendable (pid_t) -> Double? = LaunchProcesses.started
  ) {
    self.source = source
    self.started = started
  }

  /// The owners of the launch's windows on screen now, front to back, each once;
  /// `isMember` says whether a process is the launch's, asked once for each process.
  package mutating func owners(isMember: (pid_t) -> Bool) -> [pid_t] {
    var owners: [pid_t] = []
    for window in source.onScreen() where window.counts && !owners.contains(window.owner) {
      if isLaunchs(window.owner, isMember) { owners.append(window.owner) }
    }
    return owners
  }

  /// The newest process of the launch with a window on screen, which a click in the Dock
  /// or ⌘-Tab brings forward (docs/app-runtime.md § "The Dock"); nil with none.
  package mutating func newestOwner(isMember: (pid_t) -> Bool) -> pid_t? {
    let owners = owners(isMember: isMember)
    return owners.max { (known[$0]?.started ?? 0) < (known[$1]?.started ?? 0) }
  }

  private mutating func isLaunchs(_ pid: pid_t, _ isMember: (pid_t) -> Bool) -> Bool {
    let since = started(pid)
    if let remembered = known[pid], remembered.started == since { return remembered.member }
    let member = since != nil && isMember(pid)
    known[pid] = Known(started: since, member: member)
    return member
  }
}
