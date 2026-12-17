import Foundation
import Testing

/// Waits for `condition`, polling, and fails the test, by recording an issue and throwing,
/// if it hasn't held by `limit`. The limit is only a backstop, as long as a loaded Mac
/// may need (a freshly built program's first-run check alone can take many seconds): a
/// test never relies on it passing, and never carries on as if it had held.
public func waitUntil(
  _ what: String, within limit: Duration = .seconds(60),
  _ condition: () async throws -> Bool
) async throws {
  let deadline = ContinuousClock.now + limit
  while try await !condition() {
    guard ContinuousClock.now < deadline else {
      Issue.record("timed out waiting until \(what)")
      throw CancellationError()
    }
    try await Task.sleep(for: .milliseconds(20))
  }
}

/// Waits for `value` to give one, polling, and gives it; fails the test as ``waitUntil(_:within:_:)``
/// does if none has come by `limit`.
public func waitFor<T>(
  _ what: String, within limit: Duration = .seconds(60), _ value: () async throws -> T?
) async throws -> T {
  let deadline = ContinuousClock.now + limit
  while true {
    if let found = try await value() { return found }
    guard ContinuousClock.now < deadline else {
      Issue.record("timed out waiting for \(what)")
      throw CancellationError()
    }
    try await Task.sleep(for: .milliseconds(20))
  }
}

/// Whether a file exists, for waiting until a process says it's ready by making one.
public func fileExists(_ file: URL) -> Bool {
  FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
}

/// Runs `body` in a task of its own, giving its outcome, or nil if it hasn't finished by
/// `backstop`: the task is left, not awaited, so a regression that hangs fails the test.
public func finishing<T: Sendable>(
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

/// What an outcome gave, if it finished and succeeded.
public func succeeded<T>(_ outcome: Result<T, any Error>?) -> T? {
  if case .success(let value)? = outcome { return value }
  return nil
}

/// A continuation resumed once, by whichever comes first.
public final class Once<T: Sendable>: @unchecked Sendable {
  public init() {}

  private let lock = NSLock()
  private var continuation: CheckedContinuation<T, Never>?
  private var value: T?
  private var resolved = false

  public func set(_ continuation: CheckedContinuation<T, Never>) {
    let ready: Bool = lock.withLock {
      if resolved { return true }
      self.continuation = continuation
      return false
    }
    if ready, let value = lock.withLock({ value }) { continuation.resume(returning: value) }
  }

  public func resume(_ result: T) {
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
public final class Gate: @unchecked Sendable {
  public init() {}

  private let lock = NSLock()
  private var waiter: CheckedContinuation<Void, Never>?
  private var opened = false

  public var isWaiting: Bool { lock.withLock { waiter != nil } }

  public func pass() async {
    await withCheckedContinuation { continuation in
      let now = lock.withLock {
        if opened { return true }
        waiter = continuation
        return false
      }
      if now { continuation.resume() }
    }
  }

  public func open() {
    let waiting = lock.withLock {
      opened = true
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume()
  }
}
