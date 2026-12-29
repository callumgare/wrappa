import Foundation
import WrappaExecutor
import WrappaExtensionKit

// What waits for a build's signals: a step waiting for its `WITH`'s
// commands, and what fails the build (docs/wrapp/variables-and-signals.md
// § "When a signal listens").
extension SignalBus {
  /// Starts waiting for the next trigger of any of these signals, from now: a trigger
  /// before `wait` is called is kept for it.
  func expect(_ keys: Set<String>) -> UUID {
    watchers.expect(keys)
  }

  /// The trigger an `expect` waited for: which signal, and its data; nil once cancelled
  /// before it came, or when the build ends.
  func wait(_ id: UUID) async -> (key: String, data: JSONValue)? {
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        watchers.park(id, closed: closed, continuation)
      }
    } onCancel: {
      Task { await self.cancelWait(id) }
    }
  }

  func cancelWait(_ id: UUID) {
    watchers.cancelWait(id)
  }

  /// What cancels the step running, which a failure does.
  func running(_ cancel: (@Sendable () -> Void)?) {
    cancelRunning = cancel
    if cancel == nil { stepRunning = nil }
    if failure != nil { cancel?() }
  }

  /// Fails the build, cancelling the step running; the first failure is the one kept.
  func fail(_ failure: SignalFailure) {
    guard self.failure == nil else { return }
    self.failure = failure
    cancelRunning?()
  }
}
