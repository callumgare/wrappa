import Darwin
import Synchronization

/// The terminal's cursor, which `pretty` hides while it draws: shown again however the CLI
/// ends, as it would otherwise stay hidden in the person's shell. A reporter that ends shows
/// it itself; this covers the rest: `exit` (`atexit`), a second signal while cleaning up
/// (`Interrupts`) and a crash (a handler for each signal a crash raises, which shows it and
/// then lets the signal do what it did before).
enum TerminalCursor {
  /// The descriptor the cursor was hidden on, or -1 while it's shown.
  private static let hiddenOn = Atomic<Int32>(-1)
  private static let installed = Atomic<Bool>(false)

  /// The signals a crash raises: a bad access, a trap (Swift's runtime failures), an abort,
  /// and `SIGQUIT` (Ctrl-\), which dumps core as one does. A stack overflow isn't covered:
  /// its handler would need a stack of its own (`sigaltstack`), which isn't worth it here.
  static let crashSignals: [Int32] = [
    SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGQUIT,
  ]

  /// Notes that the cursor is hidden on `descriptor`, installing the handlers that show it
  /// again the first time.
  static func hidden(on descriptor: Int32) {
    hiddenOn.store(descriptor, ordering: .sequentiallyConsistent)
    guard !installed.exchange(true, ordering: .sequentiallyConsistent) else { return }
    _ = (showBytes, showCount, previous)  // made before a handler can need them
    atexit { TerminalCursor.showIfHidden() }
    for signal in crashSignals {
      var action = sigaction()
      action.__sigaction_u.__sa_handler = { number in
        TerminalCursor.showIfHidden()
        TerminalCursor.restorePrevious(number)
        raise(number)
      }
      sigemptyset(&action.sa_mask)
      action.sa_flags = 0
      _ = sigaction(signal, &action, previous + Int(signal))
    }
  }

  /// Notes that the cursor is shown again.
  static func shown() {
    hiddenOn.store(-1, ordering: .sequentiallyConsistent)
  }

  /// Shows the cursor if it's hidden. Async-signal-safe: one `write`.
  static func showIfHidden() {
    let descriptor = hiddenOn.exchange(-1, ordering: .sequentiallyConsistent)
    guard descriptor >= 0 else { return }
    _ = write(descriptor, showBytes, showCount)
  }

  /// Synchronized output ended (a frame may have been cut off inside it), then the cursor
  /// shown. Allocated once, so the handler writes it without allocating.
  private static let showText = Array("\u{1B}[?2026l\u{1B}[?25h".utf8)
  private static let showCount = showText.count
  nonisolated(unsafe) private static let showBytes: UnsafeMutablePointer<UInt8> = {
    let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: showText.count)
    pointer.initialize(from: showText, count: showText.count)
    return pointer
  }()

  /// Each crash signal's action before ours, put back before the signal is raised again.
  /// Allocated once, so the handler reads it without allocating.
  nonisolated(unsafe) private static let previous: UnsafeMutablePointer<sigaction> = {
    let pointer = UnsafeMutablePointer<sigaction>.allocate(capacity: Int(NSIG))
    pointer.initialize(repeating: sigaction(), count: Int(NSIG))
    return pointer
  }()

  private static func restorePrevious(_ signal: Int32) {
    guard signal > 0, signal < NSIG else { return }
    _ = sigaction(signal, previous + Int(signal), nil)
  }
}
