import Foundation
import Testing
import WrappaTestSupport

// Ending handlers, from M5a's second review: ending one in a cancelled task waits rather
// than spinning, a closed pool has ended everything when it returns, and a request is
// written or not as its exit is seen.
@testable import WrappaCoreInstructions
@testable import WrappaExecutor
@testable import WrappaExtensionKit

@Suite struct HandlerEndingTests {
  typealias Script = HandlerProcessTests

  // M5a's second review: a sleep in a cancelled task returns at once, so waiting by
  // sleeping spun for the whole close wait. The task runs on an executor of its own,
  // which counts the CPU time its jobs take, so other tests' work isn't counted.
  @Test func endingInACancelledTaskWaitsWithoutSpinning() async throws {
    let (folder, script) = try Script.handler("exec /bin/sleep 300\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Script.start(script)
    let executor = MeasuringExecutor()
    defer { executor.stop() }
    let ending = Task(executorPreference: executor) { () -> (Bool, HandlerExit, HandlerExit) in
      withUnsafeCurrentTask { $0?.cancel() }
      // It ignores its end closing: two seconds' wait, then SIGTERM.
      let exit = await process.end(grace: .seconds(5), closeWait: .seconds(2))
      return (Task.isCancelled, exit, await process.ended)
    }
    let outcome = await finishing(within: .seconds(60)) { await ending.value }
    let (cancelled, exit, ended) = try #require(succeeded(outcome))
    #expect(cancelled)
    #expect(exit == .signalled(SIGTERM))
    #expect(ended == exit)
    #expect(ProcessTableScan.facts(of: process.pid) == nil)
    #expect(executor.cpuTime < .milliseconds(500), "spent \(executor.cpuTime) waiting")
  }

  /// @see docs/implementation-notes.md § "A handler's socket" - a closed pool starts no
  /// more, and one started while it closed is ended at once
  @Test func closingThePoolWaitsForAProcessStillStarting() async throws {
    let (folder, script) = try Script.handler(
      #"""
      printf '%s\n' $$ > "${0%/*}/pid"
      while read -r line <&3; do :; done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let gate = Gate()
    let pool = HandlerPool(start: { implementation, _ in
      await gate.pass()
      return try await HandlerProcess.start(
        implementation: implementation, sandbox: nil, environment: [:], log: { _ in },
        helloTimeLimit: testHelloTimeLimit)
    })
    let asking = Task { try await HandlerTransportTests.ask(pool, script) }
    let reached = await waitUntil(.seconds(60)) { gate.isWaiting ? true : nil }
    #expect(reached == true)
    let closing = Task { await pool.close() }
    // Not closed while the process is still starting: a backstop's wait, not a condition,
    // as it's something that mustn't happen.
    #expect(await finishing(within: .milliseconds(300)) { await closing.value } == nil)
    gate.open()
    let closed = await finishing(within: .seconds(60)) { await closing.value }
    #expect(closed != nil)
    // By the time closing returns, the process it started is gone.
    let pid = try #require(
      (try? String(contentsOf: folder.appending(path: "pid"), encoding: .utf8))
        .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
    #expect(ProcessTableScan.facts(of: pid) == nil)
    #expect(await pool.liveCount == 0)
    await #expect(throws: CancellationError.self) { _ = try await asking.value }
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - one that exits between
  /// requests fails nothing; a request it was sent and didn't answer fails
  @Test func aRequestWhollyWrittenWhenItsExitIsSeenFails() async throws {
    for _ in 0..<20 {
      var ends: [Int32] = [0, 0]
      #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
      defer { close(ends[1]) }
      let process = HandlerProcess(
        pid: getpid(), socket: ends[0],
        implementation: .executable(URL(fileURLWithPath: "/bin/true")),
        temporary: FileManager.default.temporaryDirectory
          .appending(path: "wrappa-handler-\(UUID().uuidString)"),
        log: { _ in })
      defer { process.closeSocket() }
      let sending = Task {
        try await process.send(
          provider: "instruction", action: "signature", phase: "lint", name: nil,
          properties: [:])
      }
      // The whole line has reached the handler's end: then its exit is seen.
      let peer = ends[1]
      let line = await Task.detached { Self.readLine(peer) }.value
      #expect(line.hasSuffix("\n"))
      process.exited(.exited(0))
      do {
        _ = try await sending.value
        Issue.record("expected the request to fail")
      } catch let failure as HandlerFailure {
        #expect(failure.message.contains("with its signature request unanswered"))
      } catch {
        Issue.record("expected it to fail as unanswered, not \(error)")
        return
      }
    }
  }

  /// Reads up to and including a line break, waiting for it.
  static func readLine(_ descriptor: Int32) -> String {
    var bytes: [UInt8] = []
    var byte: UInt8 = 0
    while read(descriptor, &byte, 1) == 1 {
      bytes.append(byte)
      if byte == UInt8(ascii: "\n") { break }
    }
    return String(decoding: bytes, as: UTF8.self)
  }
}

/// An executor running each job on one thread of its own, counting the CPU time they take.
final class MeasuringExecutor: TaskExecutor, @unchecked Sendable {
  private let condition = NSCondition()
  private var jobs: [UnownedJob] = []
  private var stopped = false
  private var spent: UInt64 = 0

  init() {
    Thread.detachNewThread { [self] in run() }
  }

  /// The CPU time its jobs have taken.
  var cpuTime: Duration {
    condition.withLock { .nanoseconds(Int64(spent)) }
  }

  func enqueue(_ job: UnownedJob) {
    condition.withLock {
      jobs.append(job)
      condition.signal()
    }
  }

  func stop() {
    condition.withLock {
      stopped = true
      condition.signal()
    }
  }

  private func run() {
    while true {
      condition.lock()
      while jobs.isEmpty && !stopped { condition.wait() }
      if jobs.isEmpty {
        condition.unlock()
        return
      }
      let job = jobs.removeFirst()
      condition.unlock()
      let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
      job.runSynchronously(on: asUnownedTaskExecutor())
      let after = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
      condition.withLock { spent += after - before }
    }
  }
}
