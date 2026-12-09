import Foundation
import WrappaExecutor
import WrappaExtensionKit

// What waits for a build's signals: a step waiting for a trigger, a `START`'s
// `--fail-when`, and what fails the build (docs/wrappfile/states-and-signals.md
// § "Arming a signal").
extension SignalBus {
  /// Starts waiting for the next trigger of any of these signals, from now: a trigger
  /// before `wait` is called is kept for it.
  func expect(_ keys: Set<String>) -> UUID {
    let id = UUID()
    waits[id] = Wait(keys: keys)
    return id
  }

  /// The trigger an `expect` waited for: which signal, and its data; nil once cancelled
  /// before it came, or when the build ends.
  func wait(_ id: UUID) async -> (key: String, data: JSONValue)? {
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard var wait = waits[id] else {
          continuation.resume(returning: nil)
          return
        }
        // A trigger that came before it was waited for is kept, even once cancelled.
        if let result = wait.result {
          waits[id] = nil
          continuation.resume(returning: result)
          return
        }
        // Cancelled before it got here, its cancelling found nothing to end.
        guard !wait.cancelled, !closed, !Task.isCancelled else {
          waits[id] = nil
          continuation.resume(returning: nil)
          return
        }
        wait.continuation = continuation
        waits[id] = wait
      }
    } onCancel: {
      Task { await self.cancelWait(id) }
    }
  }

  func cancelWait(_ id: UUID) {
    guard var wait = waits[id] else { return }
    if let continuation = wait.continuation {
      waits[id] = nil
      continuation.resume(returning: nil)
    } else {
      wait.cancelled = true
      waits[id] = wait
    }
  }

  /// A `START`'s `--fail-when` signal: once it triggers, while its process is alive, the
  /// process is ended and the build fails, naming it, whatever step is running then
  /// (docs/wrappfile/processes-and-mounts.md § "Ending a process early").
  func failOnTrigger(
    _ key: String, signal: String, step: BuildEvent.Step, process: MonitoredProcess,
    stop: @escaping @Sendable () async -> Void
  ) {
    guard !closed else { return }
    failHandlers[UUID()] = FailHandler(
      key: key, signal: signal, step: step, process: process, stop: stop)
  }

  /// What cancels the step running, which a failure does.
  func running(_ cancel: (@Sendable () -> Void)?) {
    cancelRunning = cancel
    if failure != nil { cancel?() }
  }

  /// Fails the build, cancelling the step running; the first failure is the one kept.
  func fail(_ failure: SignalFailure) {
    guard self.failure == nil else { return }
    self.failure = failure
    cancelRunning?()
  }
}
