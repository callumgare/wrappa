import Foundation

// Waiting in the executor's tests on a condition, with a deadline only as a backstop.

/// Runs `body` in a task of its own, giving its outcome, or nil if it hasn't finished by
/// `backstop`: the task is left, not awaited, so a regression that hangs fails the test.
func finishing<T: Sendable>(
  within backstop: Duration, _ body: @escaping @Sendable () async throws -> T
) async -> Result<T, any Error>? {
  let once = Once<Result<T, any Error>?>()
  return await withCheckedContinuation { continuation in
    once.set(continuation)
    Task {
      do {
        once.resume(.success(try await body()))
      } catch {
        once.resume(.failure(error))
      }
    }
    Task {
      try? await Task.sleep(for: backstop)
      once.resume(nil)
    }
  }
}

/// Polls a condition until it gives a value, or nil at the backstop.
func waitUntil<T>(_ backstop: Duration, _ condition: () async -> T?) async -> T? {
  let deadline = ContinuousClock.now + backstop
  while ContinuousClock.now < deadline {
    if let value = await condition() { return value }
    try? await Task.sleep(for: .milliseconds(20))
  }
  return await condition()
}

/// What an outcome gave, if it finished and succeeded.
func succeeded<T>(_ outcome: Result<T, any Error>?) -> T? {
  if case .success(let value)? = outcome { return value }
  return nil
}

/// A continuation resumed once, by whichever comes first.
final class Once<T: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<T, Never>?
  private var value: T?
  private var resolved = false

  func set(_ continuation: CheckedContinuation<T, Never>) {
    let ready: Bool = lock.withLock {
      if resolved { return true }
      self.continuation = continuation
      return false
    }
    if ready, let value = lock.withLock({ value }) { continuation.resume(returning: value) }
  }

  func resume(_ result: T) {
    let waiting: CheckedContinuation<T, Never>? = lock.withLock {
      guard !resolved else { return nil }
      resolved = true
      value = result
      defer { continuation = nil }
      return continuation
    }
    waiting?.resume(returning: result)
  }
}

/// Holds a starter until it's opened, saying when one is waiting.
final class Gate: @unchecked Sendable {
  private let lock = NSLock()
  private var waiter: CheckedContinuation<Void, Never>?
  private var opened = false

  var isWaiting: Bool { lock.withLock { waiter != nil } }

  func pass() async {
    await withCheckedContinuation { continuation in
      let now = lock.withLock {
        if opened { return true }
        waiter = continuation
        return false
      }
      if now { continuation.resume() }
    }
  }

  func open() {
    let waiting = lock.withLock {
      opened = true
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume()
  }
}
