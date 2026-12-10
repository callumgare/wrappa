import Foundation

/// Something that happens once (a handler's exit, its finish), waited for without polling
/// and without regard to cancellation: a task that's cancelled while it ends a handler
/// still waits out each step, as a sleep would end at once and spin.
final class OneTimeEvent: @unchecked Sendable {
  private let lock = NSLock()
  private var happened = false
  private var nextWaiter = 0
  private var waiters: [Int: CheckedContinuation<Bool, Never>] = [:]

  var hasHappened: Bool { lock.withLock { happened } }

  /// It's happened: every wait ends.
  func signal() {
    let waiting = lock.withLock {
      happened = true
      defer { waiters = [:] }
      return Array(waiters.values)
    }
    for waiter in waiting { waiter.resume(returning: true) }
  }

  /// Waits until it's happened.
  func wait() async {
    _ = await wait(upTo: nil)
  }

  /// Waits until it's happened, or `limit` has passed: whether it has.
  func wait(upTo limit: Duration?) async -> Bool {
    await withCheckedContinuation { continuation in
      let id: Int? = lock.withLock {
        if happened { return nil }
        defer { nextWaiter += 1 }
        waiters[nextWaiter] = continuation
        return nextWaiter
      }
      guard let id else {
        continuation.resume(returning: true)
        return
      }
      guard let limit else { return }
      let (seconds, attoseconds) = limit.components
      let nanoseconds =
        seconds >= Int64(Int.max / 1_000_000_000)
        ? Int.max : Int(max(0, seconds)) * 1_000_000_000 + Int(max(0, attoseconds) / 1_000_000_000)
      DispatchQueue.global().asyncAfter(
        deadline: .now() + .nanoseconds(nanoseconds)
      ) { [self] in
        let waiter = lock.withLock { waiters.removeValue(forKey: id) }
        waiter?.resume(returning: false)
      }
    }
  }
}
