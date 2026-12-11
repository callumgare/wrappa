import Foundation
import WrappaExecutor

extension Builder {
  /// When the step a runner's work is part of must be done by: a `RUN`'s `--timeout`'s
  /// end, which its work is told as the time it has left (`time-left`)
  /// (docs/extensions/extension-protocol.md § "Running a command" - time-left).
  @TaskLocal static var deadline: Date?

  /// Runs `body`, cancelled once `seconds` have passed, which then throws `TimedOut` once
  /// what it started has ended: the wait for its clean-up isn't counted. `deadline` is
  /// that moment, while it runs.
  static func within(_ seconds: Double, _ body: @escaping @Sendable () async throws -> Void)
    async throws
  {
    let timedOut = Locked(false)
    let ends = Date().addingTimeInterval(seconds)
    let work = Task { try await $deadline.withValue(ends) { try await body() } }
    let timer = Task {
      do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
      timedOut.set(true)
      work.cancel()
    }
    defer { timer.cancel() }
    let result = await withTaskCancellationHandler {
      await work.result
    } onCancel: {
      work.cancel()
    }
    if timedOut.get() && !Task.isCancelled { throw TimedOut(seconds: seconds) }
    try result.get()
  }
}
