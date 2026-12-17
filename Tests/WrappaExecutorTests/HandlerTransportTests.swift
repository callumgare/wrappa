import Foundation
import Testing
import WrappaTestSupport

// Regression tests from the M5a review: a handler that stops reading, closes descriptor 3,
// leaves what it started, or is cancelled; the pool closed while it starts one; pinned
// handlers run from a checked copy; lines kept short. Each failure is found by a condition;
// the deadlines are backstops, so a regression that hangs fails rather than hanging.
@testable import WrappaCoreInstructions
@testable import WrappaExecutor
@testable import WrappaExtensionKit

@Suite struct HandlerTransportTests {
  typealias Script = HandlerProcessTests

  /// Whether a process is alive: not ended, nor a zombie.
  static func isAlive(_ pid: pid_t) -> Bool { ProcessTableScan.facts(of: pid) != nil }

  /// A pid a handler wrote to a file in its folder, once it has.
  static func recordedPid(_ file: URL) async -> pid_t? {
    await waitUntil(.seconds(60)) {
      (try? String(contentsOf: file, encoding: .utf8))
        .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
  }

  /// A request asking for a signature, as the pool sends one.
  static func ask(_ pool: HandlerPool, _ script: URL, timeLimit: Duration? = nil) async throws
    -> HandlerAnswer
  {
    try await pool.ask(
      .executable(script), sandbox: nil, provider: "instruction", action: "signature",
      phase: "lint", name: "INSTALL-FONTS", properties: [:], timeLimit: timeLimit)
  }

  static func pool() -> HandlerPool {
    HandlerPool(start: { implementation, _ in
      try await HandlerProcess.start(
        implementation: implementation, sandbox: nil, environment: [:], log: { _ in },
        helloTimeLimit: testHelloTimeLimit)
    })
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - an asking action has a
  /// time limit; one that isn't answered within it is ended
  @Test func aHandlerThatStopsReadingStillTimesOut() async throws {
    let (folder, script) = try Script.handler("exec /bin/sleep 300\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Script.start(script)
    // Far more than the socket's buffer: the write can't finish while it doesn't read.
    let big: WrappaExtensionKit.JSONValue = .string(String(repeating: "a", count: 4 << 20))
    let outcome = await finishing(within: .seconds(60)) {
      try await process.send(
        provider: "instruction", action: "signature", phase: "lint", name: "INSTALL-FONTS",
        properties: ["blob": big], timeLimit: .seconds(1))
    }
    guard case .failure(let error as HandlerFailure)? = outcome else {
      Issue.record("expected the time limit's failure, got \(String(describing: outcome))")
      await process.end(grace: .seconds(1))
      return
    }
    #expect(error.check == "handler-failed")
    #expect(error.message.contains("didn't answer signature within 1 s"))
    // The time limit ended it.
    let status = await finishing(within: .seconds(60)) { await process.finished }
    #expect(status != nil)
    #expect(!Self.isAlive(process.pid))
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - an asking action has a
  /// time limit
  @Test func thePoolIsntHeldByAHandlerThatStopsReading() async throws {
    let (folder, script) = try Script.handler("exec /bin/sleep 300\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    let pool = Self.pool()
    let asking = Task { try await Self.ask(pool, script, timeLimit: .seconds(30)) }
    // Once the process is started, the pool answers while the write waits.
    let started = await waitUntil(.seconds(60)) { await pool.liveCount == 1 ? true : nil }
    #expect(started == true)
    let answered = await finishing(within: .seconds(10)) { await pool.liveCount }
    #expect(answered != nil, "the pool's actor was held by the write")
    asking.cancel()
    _ = await asking.result
    await pool.close()
  }

  // M5a review: a socket at its end is always readable; left in the kqueue, the reader
  // thread spun.
  @Test func aHandlerClosingDescriptor3IsNoLongerWatched() async throws {
    let (folder, script) = try Script.handler("exec 3>&-\nexec /bin/sleep 300\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Script.start(script)
    let closed = await waitUntil(.seconds(60)) {
      process.socketLock.withLock { process.socket } < 0 ? true : nil
    }
    #expect(closed == true)
    #expect(!process.isOpen)
    await process.end(grace: .seconds(1), closeWait: .zero)
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - the signals go to the
  /// process's session, so what it started ends with it
  @Test func endingAHandlerEndsWhatItStarted() async throws {
    let (folder, script) = try Script.handler(
      #"""
      /bin/sleep 300 3>&- &
      printf '%s\n' $! > "${0%/*}/grandchild"
      while read -r line <&3; do :; done
      exit 0

      """#)
    let grandchildFile = folder.appending(path: "grandchild")
    var identity: ProcessIdentity?
    defer {
      identity?.signal(SIGKILL)
      try? FileManager.default.removeItem(at: folder)
    }
    let process = try await Script.start(script)
    let grandchild = try #require(await Self.recordedPid(grandchildFile))
    identity = ProcessIdentity(grandchild)
    let status = await finishing(within: .seconds(60)) {
      await process.end(grace: .seconds(5))
    }
    // It exited by itself once its end closed: no signal was needed for it.
    #expect(succeeded(status) == .exited(0))
    #expect(!Self.isAlive(grandchild))
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - `SIGKILL` once the grace
  /// has passed; the signals go to the process's session
  @Test func whatAHandlerStartedIgnoringSIGTERMIsKilled() async throws {
    let (folder, script) = try Script.handler(
      #"""
      ( trap '' TERM; exec /bin/sleep 300 ) 3>&- &
      printf '%s\n' $! > "${0%/*}/grandchild"
      while read -r line <&3; do :; done
      exit 0

      """#)
    let grandchildFile = folder.appending(path: "grandchild")
    var identity: ProcessIdentity?
    defer {
      identity?.signal(SIGKILL)
      try? FileManager.default.removeItem(at: folder)
    }
    let process = try await Script.start(script)
    let grandchild = try #require(await Self.recordedPid(grandchildFile))
    identity = ProcessIdentity(grandchild)
    let status = await finishing(within: .seconds(60)) {
      await process.end(grace: .seconds(1))
    }
    #expect(succeeded(status) == .exited(0))
    #expect(!Self.isAlive(grandchild))
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - `execute` ends when the
  /// build or launch is interrupted
  @Test func cancellingARequestEndsItsProcess() async throws {
    let (folder, script) = try Script.handler("while read -r line <&3; do :; done\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Script.start(script)
    let sending = Task {
      try await process.send(
        provider: "instruction", action: "execute", phase: "build", name: "INSTALL-FONTS",
        properties: [:])
    }
    let written = await waitUntil(.seconds(60)) {
      process.lock.withLock { process.pending.values.contains(where: \.written) } ? true : nil
    }
    #expect(written == true)
    sending.cancel()
    let outcome = await finishing(within: .seconds(60)) { try await sending.value }
    guard case .failure(let error)? = outcome else {
      Issue.record("expected the request to be cancelled, got \(String(describing: outcome))")
      return
    }
    #expect(error is CancellationError)
    let status = await finishing(within: .seconds(60)) { await process.finished }
    #expect(succeeded(status) == .exited(0))
  }

  // M5a review: an actor's call is interleaved at an await, so the pool can be closed
  // while it starts a process.
  @Test func aProcessStartedAsThePoolClosesIsEnded() async throws {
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
    let asking = Task { try await Self.ask(pool, script) }
    let reached = await waitUntil(.seconds(60)) { gate.isWaiting ? true : nil }
    #expect(reached == true)
    // Closing waits for the process still starting (HandlerEndingTests).
    let closing = Task { await pool.close() }
    gate.open()
    await closing.value
    let outcome = await finishing(within: .seconds(60)) { try await asking.value }
    guard case .failure(let error)? = outcome else {
      Issue.record("expected the ask to fail, got \(String(describing: outcome))")
      return
    }
    #expect(error is CancellationError)
    let pid = try #require(await Self.recordedPid(folder.appending(path: "pid")))
    // Gone, and forgotten, by the time closing returned.
    #expect(!Self.isAlive(pid))
    #expect(await pool.liveCount == 0)
    await #expect(throws: CancellationError.self) { _ = try await Self.ask(pool, script) }
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - one that exits between
  /// requests fails nothing
  @Test func thePoolForgetsAProcessThatExitedBetweenRequests() async throws {
    let (folder, script) = try Script.handler(
      #"""
      printf '%s\n' $$ > "${0%/*}/pid"
      read -r line <&3
      rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '{"type":"response","id":"%s","signature":{}}\n' "$id" >&3
      exit 0

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let pool = Self.pool()
    _ = try await Self.ask(pool, script)
    let first = try #require(await Self.recordedPid(folder.appending(path: "pid")))
    let gone = await waitUntil(.seconds(60)) { Self.isAlive(first) ? nil : true }
    #expect(gone == true)
    _ = try await Self.ask(pool, script)
    // The first is forgotten; the second too, if it's been seen to exit already.
    let pruned = await waitUntil(.seconds(60)) { await pool.liveCount <= 1 ? true : nil }
    #expect(pruned == true)
    await pool.close()
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - wrappa starts another
  /// when a request can't be sent because the process has just closed its end
  @Test func aRequestNotYetWrittenWhenItExitsCanBeSentAgain() async throws {
    let temporary = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-handler-\(UUID().uuidString)")
    let process = HandlerProcess(
      pid: getpid(), socket: -1, implementation: .executable(URL(fileURLWithPath: "/bin/true")),
      temporary: temporary, log: { _ in })
    process.writer.suspend()
    let sending = Task {
      try await process.send(
        provider: "instruction", action: "signature", phase: "lint", name: nil, properties: [:])
    }
    let waiting = await waitUntil(.seconds(60)) {
      process.lock.withLock { process.pending.values.contains { $0.continuation != nil } }
        ? true : nil
    }
    #expect(waiting == true)
    process.exited(.exited(0))
    process.writer.resume()
    await #expect(throws: HandlerNotRunning.self) { _ = try await sending.value }
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - a request is sent again
  /// to a fresh process once
  @Test func aRequestThatCantBeSentTwiceFailsNamingTheHandler() async throws {
    let (folder, script) = try Script.handler("exit 0\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    let pool = Self.pool()
    do {
      _ = try await Self.ask(pool, script)
      Issue.record("expected the ask to fail")
    } catch let failure as HandlerFailure {
      #expect(failure.check == "handler-failed")
      #expect(failure.message.contains(script.path(percentEncoded: false)))
      #expect(!failure.message.contains("HandlerNotRunning"))
    }
    await pool.close()
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - pinned by
  /// `--checksum`
  @Test func aPinnedHandlerRunsFromItsCheckedCopy() async throws {
    let (folder, script) = try Script.handler(
      #"""
      while read -r line <&3; do
        rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
        printf '{"type":"response","id":"%s","signature":{"from":"original"}}\n' "$id" >&3
      done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let checksum = try Checksum.ofSynchronously(script).description
    let copies = HandlerCopies()
    let implementation = try HandlerImplementation.read(
      path: script.path(percentEncoded: false), checksum: checksum, folder: folder,
      access: Access(), arch: "arm64", searchPath: [], copies: copies)
    #expect(implementation.program.path.hasPrefix(copies.folder.path))
    // Swapped after it was read and checked: what runs is still what was checked.
    try "#!/bin/sh\nexit 3\n".write(to: script, atomically: false, encoding: .utf8)
    let process = try await HandlerProcess.start(
      implementation: implementation, sandbox: nil, environment: [:], log: { _ in },
      helloTimeLimit: testHelloTimeLimit)
    let answer = try await HandlerClient(process: process, timeLimit: .seconds(60)).ask(
      provider: "instruction", action: "signature", phase: "lint", name: "INSTALL-FONTS",
      properties: [:])
    #expect(answer["signature"]?["from"] == "original")
    await process.end(grace: .seconds(5))
    // A copy that doesn't match fails, as the file would.
    #expect(throws: HandlerFailure.self) {
      _ = try HandlerImplementation.read(
        path: script.path(percentEncoded: false), checksum: checksum, folder: folder,
        access: Access(), arch: "arm64", searchPath: [], copies: HandlerCopies())
    }
  }

  // M5a review: a handler's output is split into lines of at most 64 KiB, each marked
  // where it's cut, without copying the rest of the buffer for each line.
  @Test func outputLinesAreCutAt64KiB() {
    var splitter = LineSplitter()
    var lines: [String] = []
    let long = [UInt8](repeating: UInt8(ascii: "a"), count: 150_000)
    for start in stride(from: 0, to: long.count, by: 10_000) {
      lines += splitter.append(long[start..<min(start + 10_000, long.count)])
    }
    lines += splitter.append(Array("\nshort\nlast".utf8)[...])
    lines += splitter.finish()
    #expect(lines.count == 5)
    #expect(lines[0] == String(repeating: "a", count: 65536) + LineSplitter.cutMarker)
    #expect(lines[1] == String(repeating: "a", count: 65536) + LineSplitter.cutMarker)
    #expect(lines[2] == String(repeating: "a", count: 150_000 - 2 * 65536))
    #expect(lines[3...] == ["short", "last"])
  }

  // M5a review: a message quotes a line it couldn't use, not all of one that may be 64 MiB.
  @Test func aBadLineIsQuotedShort() {
    let line = #"{"type":"hello","x":""# + String(repeating: "a", count: 1 << 20) + #""}"#
    #expect(throws: HandlerProtocolError.self) { _ = try HandlerMessage(line: line) }
    do {
      _ = try HandlerMessage(line: line)
    } catch {
      #expect("\(error)".count < 400)
    }
  }

  /// @see docs/extensions/extension-protocol.md § "Messages" - what the handler starts
  /// doesn't inherit descriptor 3
  @Test func theKitsChildProgramInheritsOnlyItsStandardDescriptors() async throws {
    var ends: [Int32] = [0, 0]
    #expect(pipe(&ends) == 0)
    let high: Int32 = 213
    #expect(dup2(ends[1], high) == high)
    defer {
      close(high)
      close(ends[0])
      close(ends[1])
    }
    let status = try await ChildProgram.run(
      "/bin/sh", arguments: ["-c", "[ -e /dev/fd/\(high) ] && exit 7; exit 0"],
      environment: [:], in: FileManager.default.temporaryDirectory)
    #expect(status == 0)
  }
}
