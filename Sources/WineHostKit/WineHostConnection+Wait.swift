import CoreFoundation
import Foundation

/// Where a wait for the driver's answer to one of the host's questions sleeps: on the main
/// thread, the main run loop in a mode of its own, with nothing in it but a source that
/// wakes it; elsewhere, a condition. The receiving queue wakes both when it keeps an
/// answer, and a connection ending wakes them too.
///
/// The plain driver waits for its own queries in a private run-loop mode as well; here no
/// driver message runs inside the wait, as each reaches the host through the main queue,
/// which doesn't run in the mode.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a drag onto a window
enum AnswerWait {
  /// The run-loop mode the main thread waits in.
  static let mode = CFRunLoopMode("WineHostAnswerWait" as CFString)

  /// The source that wakes the main thread's wait: added to the main run loop in the
  /// wait's mode alone, doing nothing when it fires but end the wait's turn.
  private nonisolated(unsafe) static let source: CFRunLoopSource = {
    var context = CFRunLoopSourceContext()
    context.perform = { _ in }
    let source = CFRunLoopSourceCreate(nil, 0, &context)!
    CFRunLoopAddSource(CFRunLoopGetMain(), source, mode)
    return source
  }()

  private static let condition = NSCondition()

  /// Runs the main run loop in the wait's mode for up to `limit`, or until woken.
  static func run(for limit: Duration) {
    _ = source
    let (seconds, attoseconds) = limit.components
    CFRunLoopRunInMode(mode, Double(seconds) + Double(attoseconds) / 1e18, true)
  }

  /// Sleeps off the main thread for up to `limit`, or until woken.
  static func sleep(for limit: Duration) {
    let (seconds, attoseconds) = limit.components
    condition.lock()
    _ = condition.wait(
      until: Date(timeIntervalSinceNow: Double(seconds) + Double(attoseconds) / 1e18))
    condition.unlock()
  }

  /// Wakes every wait, to look again for its answer.
  static func wake() {
    CFRunLoopSourceSignal(source)
    CFRunLoopWakeUp(CFRunLoopGetMain())
    condition.lock()
    condition.broadcast()
    condition.unlock()
  }
}
