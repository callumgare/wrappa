import Darwin
import Dispatch

/// The signals that quit the app: SIGTERM (Quit in the Dock menu, ⌘Q, the quit Apple
/// event macOS sends at log out), SIGINT and SIGHUP (docs/app-runtime.md § "Quitting").
/// They're handled on the main queue, through dispatch sources, so the launcher's main
/// thread stays free for its run loop, and never end the launcher before its launch has
/// ended.
package final class QuitSignals: Sendable {
  package static let numbers: [Int32] = [SIGTERM, SIGINT, SIGHUP]

  private let sources: [any DispatchSourceSignal]

  /// Starts handling them, each by `handler`, until this is let go of.
  package init(queue: DispatchQueue = .main, _ handler: @escaping @Sendable (Int32) -> Void) {
    sources = Self.numbers.map { number in
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
      source.setEventHandler { handler(number) }
      source.resume()
      return source
    }
  }

  deinit {
    for source in sources { source.cancel() }
  }
}
