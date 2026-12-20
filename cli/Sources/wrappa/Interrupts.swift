import Dispatch
import Foundation

/// A command stopped by a signal: its work was cancelled and cleaned up, and it exits with
/// 128 plus the signal's number (docs/cli.md § "Stopping a build").
struct Interrupted: Error {
  var signal: Int32
}

/// Runs a command's work so that SIGINT, SIGTERM or SIGHUP cancel it rather than kill the
/// CLI outright, which would leave the processes it started (in sessions of their own)
/// running, and its mounts, locks and session folders behind.
/// docs/cli.md § "Stopping a build"
///
/// The first signal cancels the work and waits for its cleanup; a second exits at once,
/// saying what may be left behind.
final class Interrupts: @unchecked Sendable {
  static let signals: [Int32] = [SIGINT, SIGTERM, SIGHUP]

  private let lock = NSLock()
  private var received: Int32?
  private var sources: [DispatchSourceSignal] = []
  private let queue = DispatchQueue(label: "wrappa.interrupts")
  private var beforeExitingAtOnce: @Sendable () -> Bool = { true }

  /// Runs `work` in a task of its own, cancelled by the first signal. Throws `Interrupted`
  /// when a signal cancelled it and it ended cancelled. `beforeExitingAtOnce` clears what's
  /// on the screen before a second signal's line is written, false when it couldn't.
  static func cancelling<T: Sendable>(
    beforeExitingAtOnce: @escaping @Sendable () -> Bool = { true },
    _ work: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let interrupts = Interrupts()
    interrupts.beforeExitingAtOnce = beforeExitingAtOnce
    let task = Task { try await work() }
    interrupts.install { task.cancel() }
    defer { interrupts.uninstall() }
    do {
      return try await task.value
    } catch is CancellationError {
      if let signal = interrupts.firstSignal { throw Interrupted(signal: signal) }
      throw CancellationError()
    }
  }

  var firstSignal: Int32? { lock.withLock { received } }

  private func install(cancel: @escaping @Sendable () -> Void) {
    for number in Self.signals {
      // The default action would end the CLI before the work can clean up.
      Darwin.signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
      source.setEventHandler { [self] in
        let isFirst = lock.withLock {
          guard received == nil else { return false }
          received = number
          return true
        }
        if isFirst {
          cancel()
        } else {
          Self.exitAtOnce(number, cleared: beforeExitingAtOnce())
        }
      }
      source.resume()
      sources.append(source)
    }
  }

  private func uninstall() {
    for source in sources { source.cancel() }
    sources = []
    for number in Self.signals { Darwin.signal(number, SIG_DFL) }
  }

  /// A second signal while cleaning up: stops without waiting for it, on a line of its own
  /// where `pretty`'s live rows were, or after what's written when they couldn't be cleared.
  private static func exitAtOnce(_ number: Int32, cleared: Bool) -> Never {
    // `_exit` runs no `atexit` handler: the cursor `pretty` hid is shown here.
    TerminalCursor.showIfHidden()
    FileHandle.standardError.write(
      Data(
        ((cleared ? "" : "\n")
          + "error: stopped before cleaning up: processes the build started may still be "
          + "running, and its mounts, locks and session folders may be left behind\n").utf8))
    _exit(128 + number)
  }
}
