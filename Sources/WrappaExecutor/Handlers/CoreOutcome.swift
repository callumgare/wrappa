import Foundation
import WrappaExtensionKit

/// A request's outcome in-process, given once, by whichever comes first: its answer, its
/// time limit, or its cancellation; whoever waits for it is resumed then, as a program's
/// request is by ``HandlerProcess/resolve(_:with:)``.
final class CoreOutcome: @unchecked Sendable {
  private let lock = NSLock()
  private var result: Result<HandlerResponse, any Error>?
  private var waiter: CheckedContinuation<HandlerResponse, any Error>?

  var isResolved: Bool { lock.withLock { result != nil } }

  /// Gives it its outcome, unless it has one: whether this was it.
  @discardableResult
  func resolve(_ outcome: Result<HandlerResponse, any Error>) -> Bool {
    let (resolved, waiting) = lock.withLock {
      () -> (Bool, CheckedContinuation<HandlerResponse, any Error>?) in
      guard result == nil else { return (false, nil) }
      result = outcome
      defer { waiter = nil }
      return (true, waiter)
    }
    waiting?.resume(with: outcome)
    return resolved
  }

  func value() async throws -> HandlerResponse {
    try await withCheckedThrowingContinuation { continuation in
      let known = lock.withLock { () -> Result<HandlerResponse, any Error>? in
        if let result { return result }
        waiter = continuation
        return nil
      }
      if let known { continuation.resume(with: known) }
    }
  }
}
