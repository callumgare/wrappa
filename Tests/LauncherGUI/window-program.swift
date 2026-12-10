// The program the GUI check's apps launch (Scripts/check-launcher-gui): an AppKit
// executable, with no bundle, that opens one window after a while, as a game's does. It
// never activates itself, so what brings it forward is the launcher's hand-off
// (docs/app-runtime.md § "Launching", step 4). Compiled by the script with swiftc; never
// shipped, and not part of the package.
//
//   window-program [--window-after=<seconds>] [--exit-after=<seconds>] [--exit=<status>]
//                  [--detach] [--ignore-term] [--name=<text>]
//
//   --window-after   seconds before the window opens (2)
//   --exit-after     exits 0 that long after the window opens (never)
//   --exit           exits with this status at once, opening no window
//   --detach         starts itself again in a session of its own with an empty
//                    environment, its parent then exiting, so only the responsible pid
//                    finds it (docs/implementation-notes.md § "The launcher's windows")
//   --ignore-term    ignores SIGTERM, so a quit has to kill it
import AppKit
import Darwin

var windowAfter = 2.0
var exitAfter: Double?
var detach = false
var name = "GUI check"
for argument in CommandLine.arguments.dropFirst() {
  let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
  switch parts[0] {
  case "--window-after": windowAfter = Double(parts[1]) ?? windowAfter
  case "--exit-after": exitAfter = Double(parts[1])
  case "--exit": exit(Int32(parts[1]) ?? 1)
  case "--detach": detach = true
  case "--ignore-term": signal(SIGTERM, SIG_IGN)
  case "--name": name = parts[1]
  default: break
  }
}

if detach {
  var attributes: posix_spawnattr_t?
  posix_spawnattr_init(&attributes)
  posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
  let arguments = CommandLine.arguments.filter { $0 != "--detach" }
  var words: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
  var environment: [UnsafeMutablePointer<CChar>?] = [nil]
  var pid: pid_t = 0
  let started = posix_spawn(&pid, arguments[0], nil, &attributes, &words, &environment)
  print("started itself detached: \(started == 0 ? "pid \(pid)" : "error \(started)")")
  exit(started == 0 ? 0 : 1)
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
DispatchQueue.main.asyncAfter(deadline: .now() + windowAfter) {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 420, height: 160),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
  window.title = "\(name) (pid \(getpid()))"
  let label = NSTextField(labelWithString: "The program's window: pid \(getpid())")
  label.frame = NSRect(x: 20, y: 70, width: 380, height: 24)
  window.contentView?.addSubview(label)
  window.isReleasedWhenClosed = false
  window.center()
  // Ordered front without activating: the launcher hands it the front.
  window.orderFrontRegardless()
  print("window shown")
  if let exitAfter {
    DispatchQueue.main.asyncAfter(deadline: .now() + exitAfter) { exit(0) }
  }
}
application.run()
