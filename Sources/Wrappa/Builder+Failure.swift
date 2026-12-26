import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// What a step's failure fails the build with, and what the builder waits for off the
// threads tasks share.
extension Builder {
  /// Ends every run still open as the build fails, the failure's `error` on the run it's
  /// the failure of: the one it names, while that's open, or else the innermost open,
  /// which failed on its own (a stage's signals, a link out of the app), the error placed
  /// there when it names none. None carries it when the run it names carried it already.
  /// docs/formats/events.md § "An error" - a failed statement-ended carries error
  func endOpen(failing failure: inout WrappaError) -> WrappaError {
    if let run = failure.run, cursor.endedWithError(run) {
      cursor.endAll("failed")
      return failure
    }
    guard
      let carrier = failure.run.flatMap({ cursor.isOpen($0) ? $0 : nil }) ?? cursor.innermostOpen
    else {
      cursor.endAll("failed")
      return failure
    }
    if failure.run == nil { failure.place(place(of: carrier)) }
    cursor.endAll("failed", error: failure.json, on: carrier)
    return failure
  }

  /// A run's place, as an error has it: the run, its statement, and where that's written.
  func place(of run: Int) -> ErrorPlace {
    let statement = plan.run(run)?.statement
    let at = statement.flatMap { id in
      plan.statements.first { $0.id == id }?.content.first { $0.at != nil }?.at
    }
    return ErrorPlace(run: run, statement: statement, at: at)
  }

  /// What a step's failure fails the build with (docs/swift-api.md § "Failing").
  func failure(_ error: any Error, step: BuildStep, lastLines: [String])
    -> WrappaError
  {
    var failed = wrapped(error, step: step, lastLines: lastLines)
    // docs/extensions/protocol/needs.md § "`download`: getting a file" - what a
    // handler may not learn (a file's hash) is kept apart, for a call's answer.
    if failed.forHandler == nil, let answered = error as? any AnsweredToHandler {
      failed.forHandler = "\(step.label) failed: \(answered.forHandler)"
    }
    return failed
  }

  private func wrapped(_ error: any Error, step: BuildStep, lastLines: [String])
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
        code: .lockTimedOut, step: step, failed: timedOut,
        lock: .init(lock: lock, stores: stores, holder: timedOut.holder))
    case let ended as EndedBySignal:
      return WrappaError(
        code: .stepFailed, step: step, failed: ended,
        lastLines: lastLines)
    case let own as FailedByOwn:
      return WrappaError(
        code: .stepFailed, step: step, failed: own,
        lastLines: lastLines)
    case let exit as StepExit:
      return WrappaError(
        code: .stepFailed, step: step, failed: exit,
        exitCode: exit.status, lastLines: lastLines)
    case let error as WrappaError:
      return error
    case let failed as DownloadFailed:
      // Each URL, and why it failed.
      return WrappaError(
        code: .downloadFailed, step: step, failed: failed,
        lastLines: lastLines,
        failures: failed.failures.map { .init(url: $0.url, reason: $0.reason) })
    default:
      return WrappaError(
        code: .stepFailed, step: step, failed: error,
        lastLines: lastLines)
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
