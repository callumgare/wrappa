import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// What a step's failure fails the build with, and what the builder waits for off the
// threads tasks share.
extension Builder {
  /// What a step's failure fails the build with (docs/swift-api.md § "Failing").
  func failure(_ error: any Error, step: BuildEvent.Step, lastLines: [String])
    -> WrappaError
  {
    var failed = wrapped(error, step: step, lastLines: lastLines)
    // docs/extensions/extension-protocol.md § "`download`: getting a file" - what a
    // handler may not learn (a file's hash) is kept apart, for a call's answer.
    if failed.forHandler == nil, let answered = error as? any AnsweredToHandler {
      failed.forHandler = "\(step.label) failed: \(answered.forHandler)"
    }
    return failed
  }

  private func wrapped(_ error: any Error, step: BuildEvent.Step, lastLines: [String])
    -> WrappaError
  {
    switch error {
    case let timedOut as LockTimedOut:
      // lock-timed-out: the lock, its stores, its holder.
      let lock =
        timedOut.location.declaration.lock
        ?? StoreLockKey(
          key: timedOut.location.key, sharedBy: timedOut.location.declaration.sharedBy)
      let stores = plan.stores.filter { $0.lock == lock }.flatMap(\.names).sorted()
      return WrappaError(
        code: .lockTimedOut, summary: "\(step.label) failed: \(timedOut)", step: step,
        lock: .init(lock: lock, stores: stores, holder: timedOut.holder))
    case let ended as EndedBySignal:
      return WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(ended)", step: step,
        lastLines: lastLines)
    case let exit as StepExit:
      return WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(exit)", step: step,
        exitCode: exit.status, lastLines: lastLines)
    case let error as WrappaError:
      return error
    case let failed as DownloadFailed:
      // Each URL, and why it failed.
      return WrappaError(
        code: .downloadFailed, summary: "\(step.label) failed: \(failed)", step: step,
        lastLines: lastLines,
        failures: failed.failures.map { .init(url: $0.url, reason: $0.reason) })
    default:
      return WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(error)", step: step,
        lastLines: lastLines)
    }
  }
}

extension Builder {
  /// Runs work that waits for a program on a thread of its own, so it doesn't hold one
  /// of the threads every task shares (a build's watchers and steps among them).
  static func offThePool<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws
    -> T
  {
    try await withCheckedThrowingContinuation { continuation in
      Thread.detachNewThread { continuation.resume(with: Result { try work() }) }
    }
  }
}

/// The last lines a step wrote, for its failure.
final class LastLines: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [String] = []
  static let count = 20

  func append(_ line: String) {
    lock.withLock {
      kept.append(line)
      if kept.count > Self.count { kept.removeFirst(kept.count - Self.count) }
    }
  }

  var lines: [String] { lock.withLock { kept } }
}
