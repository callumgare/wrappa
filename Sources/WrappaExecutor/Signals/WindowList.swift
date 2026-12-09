import CoreGraphics
import Foundation

/// The owners of the windows on screen, by their pids.
enum WindowList {
  static func owners() -> Set<pid_t> {
    guard
      let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
        as? [[String: Any]]
    else { return [] }
    return Set(windows.compactMap { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value })
  }
}
