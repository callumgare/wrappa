// What Scripts/check-launcher-gui reads of the screen and sends to apps, compiled by the
// script with swiftc. It reads only what needs no permission: the window list (owners,
// layers, no titles), the frontmost app, and processes' responsible pids
// (docs/implementation-notes.md § "The launcher's windows"). Never shipped.
//
//   probe windows                 "<pid> <layer> <width>x<height>" for each window on
//                                 screen, front to back
//   probe front                   the frontmost app's pid
//   probe app <bundle id>         the pid of the running app with that id, if any
//   probe responsible-for <pid>   "<pid> <path>" for each process <pid> is responsible for
//   probe activate <bundle id>    activates a running app (Finder, to go elsewhere)
//   probe quit <pid>              sends the app the quit Apple event
import AppKit
import CoreGraphics
import Darwin

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else {
  FileHandle.standardError.write(Data("probe: no command\n".utf8))
  exit(2)
}

switch command {
case "windows":
  let windows =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
  for window in windows {
    let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.intValue ?? 0
    let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
    let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let width = (bounds["Width"] as? NSNumber)?.intValue ?? 0
    let height = (bounds["Height"] as? NSNumber)?.intValue ?? 0
    print("\(owner) \(layer) \(width)x\(height)")
  }
case "front":
  if let front = NSWorkspace.shared.frontmostApplication { print(front.processIdentifier) }
case "app":
  for app in NSRunningApplication.runningApplications(withBundleIdentifier: arguments[1]) {
    print(app.processIdentifier)
  }
case "responsible-for":
  typealias Responsible = @convention(c) (pid_t) -> pid_t
  guard let pid = pid_t(arguments[1]),
    let symbol = dlsym(
      UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
  else { exit(1) }
  let responsible = unsafeBitCast(symbol, to: Responsible.self)
  var pids = [pid_t](repeating: 0, count: 16384)
  let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
  for other in pids.prefix(Int(max(count, 0))) where other != pid && responsible(other) == pid {
    var path = [CChar](repeating: 0, count: 4096)
    proc_pidpath(other, &path, UInt32(path.count))
    print("\(other) \(String(cString: path))")
  }
case "activate":
  NSRunningApplication.runningApplications(withBundleIdentifier: arguments[1]).first?
    .activate()
case "quit":
  guard let pid = pid_t(arguments[1]), let app = NSRunningApplication(processIdentifier: pid)
  else { exit(1) }
  exit(app.terminate() ? 0 : 1)
default:
  FileHandle.standardError.write(Data("probe: unknown command \(command)\n".utf8))
  exit(2)
}
