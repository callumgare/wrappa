import Foundation
import WrappaExecutor

extension Builder {
  /// Runs `body`, cancelled once `seconds` have passed, which then throws `TimedOut` once
  /// what it started has ended: the wait for its clean-up isn't counted.
  static func within(_ seconds: Double, _ body: @escaping @Sendable () async throws -> Void)
    async throws
  {
    let timedOut = Locked(false)
    let work = Task { try await body() }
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
