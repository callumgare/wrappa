import Foundation
import Testing
import WrappaTestSupport

// An execute step's work and its own requests (`ExecuteWork`, `ExecuteResponder`): one
// request at a time but a trigger, and none left running once the work has answered or
// been cancelled. Each handler is a `/bin/sh` script, run unsandboxed, as at launch; the
// calls it makes are answered by closures standing in for the builder's and the
// launcher's, which record what happened to them.
@testable import WrappaCoreInstructions
@testable import WrappaExecutor
@testable import WrappaExtensionKit

@Suite struct ExecuteWorkTests {
  /// What the calls a test's responder ran did: each mark in order.
  final class CallMarks: @unchecked Sendable {
    private let lock = NSLock()
    private var marks: [String] = []

    func add(_ mark: String) { lock.withLock { marks.append(mark) } }
    var all: [String] { lock.withLock { marks } }
  }

  static let runTrue: WrappaExtensionKit.JSONValue = [
    "instruction": "RUN", "options": [], "arguments": ["true"],
  ]
  static let callLine =
    #"{"type":"request","id":"%s","action":"call","instruction":"RUN","options":[],"arguments":["true"]}"#

  /// Runs a handler script's `execute` with a responder for `calls` declared calls, each
  /// run by `runCall`.
  static func run(
    _ body: String, calls: Int, signals: [String: WrappaExtensionKit.JSONValue] = [:],
    runCall: @escaping ExecuteResponder.CallRunner
  ) async throws -> (folder: URL, outcome: Result<Void, any Error>?) {
    try await run(body, calls: calls, signals: signals, runCallIn: { _ in runCall })
  }

  /// Runs a handler script's `execute`, each call run by what `runCallIn` gives for the
  /// test's folder, the handler's.
  static func run(
    _ body: String, calls: Int, signals: [String: WrappaExtensionKit.JSONValue] = [:],
    runCallIn: (URL) -> ExecuteResponder.CallRunner
  ) async throws -> (folder: URL, outcome: Result<Void, any Error>?) {
    let (folder, script) = try HandlerProcessTests.handler(body)
    let runCall = runCallIn(folder)
    let temp = folder.appending(path: "temp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let responder = ExecuteResponder(
      rules: ExecuteRules(
        calls: Array(repeating: runTrue, count: calls), downloads: [],
        unlistedDownloads: false, signals: signals, process: false, ready: false),
      named: "INSTALL-FONTS", runCall: runCall,
      fetch: { _, _, _, _ in throw ExecuteFailed("nothing is fetched here") },
      trigger: { _, _ in })
    let outcome = await finishing(within: .seconds(60)) {
      _ = try await ExecuteWork.run(
        .executable(script),
        request: ExecuteRequest(
          name: "INSTALL-FONTS", phase: .build, input: [:], tree: folder, temp: temp,
          granted: [:]), sandbox: nil, environment: [:], responder: responder,
        output: { _, _ in }, helloTimeLimit: testHelloTimeLimit)
    }
    return (folder, outcome)
  }

  /// A call that waits until it's cancelled, marking both; with `folder`, it makes
  /// `started` there once it has, for a handler to wait for.
  static func waitingCall(_ marks: CallMarks, folder: URL? = nil) -> ExecuteResponder.CallRunner {
    { index in
      marks.add("call \(index) started")
      if let folder {
        FileManager.default.createFile(
          atPath: folder.appending(path: "started").path(percentEncoded: false), contents: nil)
      }
      do {
        try await Task.sleep(for: .seconds(30))
        marks.add("call \(index) finished")
      } catch {
        marks.add("call \(index) cancelled")
      }
      return ["ok": true]
    }
  }

  /// A call that lasts until the handler has read the answer to the request it made while
  /// this one waited (it writes the first answer it reads to `marks`), marking its start
  /// and end: so that request is made while this one waits, however slow a loaded Mac is.
  static func callLastingUntilAnswered(_ marks: CallMarks, folder: URL)
    -> ExecuteResponder.CallRunner
  {
    { index in
      marks.add("call \(index) started")
      _ = await waitUntil(.seconds(60)) {
        HandlerProcessTests.marks(in: folder).isEmpty ? nil : true
      }
      marks.add("call \(index) finished")
      return ["ok": true]
    }
  }

  static func message(_ outcome: Result<Void, any Error>?) -> String? {
    guard case .failure(let error)? = outcome else { return nil }
    return "\(error)"
  }

  /// @see docs/extensions/extension-protocol.md § "The handler's requests" - one at a
  /// time: one sent while another waits for its answer is answered with an error, and
  /// fails the step
  @Test func aCallWhileAnotherWaitsIsRefusedAndFailsTheStep() async throws {
    let marks = CallMarks()
    let (folder, outcome) = try await Self.run(
      #"""
      read -r execute <&3
      rest=${execute#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '\#(Self.callLine)\n' c1 >&3
      printf '\#(Self.callLine)\n' c2 >&3
      read -r first <&3
      printf '%s\n' "$first" >> "$marks"
      read -r second <&3
      printf '%s\n' "$second" >> "$marks"
      printf '{"type":"response","id":"%s"}\n' "$id" >&3
      while read -r line <&3; do :; done

      """#, calls: 2, runCallIn: { Self.callLastingUntilAnswered(marks, folder: $0) })
    defer { try? FileManager.default.removeItem(at: folder) }
    let answered = HandlerProcessTests.marks(in: folder)
    #expect(answered.contains(#""id":"c2""#) && answered.contains("one request at a time"))
    #expect(marks.all == ["call 0 started", "call 0 finished"])
    #expect(Self.message(outcome)?.contains("one request at a time") == true)
  }

  /// @see docs/extensions/extension-protocol.md § "The handler's requests" - a handler
  /// that answers its execute with one of its own requests unanswered fails its step;
  /// the request is cancelled, and ended before the step is
  @Test func answeringWithACallUnansweredFailsTheStepAndEndsTheCall() async throws {
    let marks = CallMarks()
    let (folder, outcome) = try await Self.run(
      #"""
      read -r execute <&3
      rest=${execute#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '\#(Self.callLine)\n' c1 >&3
      i=0; until [ -e "${0%/*}/started" ] || [ $i -gt 1200 ]; do i=$((i+1)); /bin/sleep 0.05; done
      printf '{"type":"response","id":"%s"}\n' "$id" >&3
      while read -r line <&3; do :; done

      """#, calls: 1, runCallIn: { Self.waitingCall(marks, folder: $0) })
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(outcome != nil)
    // Ended before the step was: nothing of the call runs after it.
    #expect(marks.all == ["call 0 started", "call 0 cancelled"])
    #expect(Self.message(outcome)?.contains("call unanswered") == true)
  }

  /// @see docs/extensions/extension-protocol.md § "The handler's requests" - one still
  /// waiting when it answers its execute fails the step
  ///
  /// Decided as its answer is read: a call whose response wasn't yet written then fails
  /// the step, however quickly it's answered after, so the outcome doesn't depend on
  /// timing.
  @Test func answeringBeforeAQuickCallIsWrittenAlwaysFailsTheStep() async throws {
    for _ in 0..<10 {
      let (folder, outcome) = try await Self.run(
        #"""
        read -r execute <&3
        rest=${execute#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
        printf '\#(Self.callLine)\n{"type":"response","id":"%s"}\n' c1 "$id" >&3
        while read -r line <&3; do :; done

        """#, calls: 1
      ) { _ in ["ok": true] }
      defer { try? FileManager.default.removeItem(at: folder) }
      #expect(Self.message(outcome)?.contains("call unanswered") == true)
    }
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - wrappa ends a process
  /// when its step is cancelled; what it was asked to run for the step is cancelled
  /// with it
  @Test func cancellingTheStepCancelsTheCallItWaitsFor() async throws {
    let marks = CallMarks()
    let (folder, script) = try HandlerProcessTests.handler(
      #"""
      read -r execute <&3
      printf '\#(Self.callLine)\n' c1 >&3
      while read -r line <&3; do :; done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let temp = folder.appending(path: "temp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let responder = ExecuteResponder(
      rules: ExecuteRules(
        calls: [Self.runTrue], downloads: [], unlistedDownloads: false, signals: [:],
        process: false, ready: false),
      named: "INSTALL-FONTS", runCall: Self.waitingCall(marks),
      fetch: { _, _, _, _ in throw ExecuteFailed("nothing is fetched here") },
      trigger: { _, _ in })
    let work = Task {
      _ = try await ExecuteWork.run(
        .executable(script),
        request: ExecuteRequest(
          name: "INSTALL-FONTS", phase: .build, input: [:], tree: folder, temp: temp,
          granted: [:]), sandbox: nil, environment: [:], responder: responder,
        output: { _, _ in }, helloTimeLimit: testHelloTimeLimit)
    }
    let started = await waitUntil(.seconds(30)) {
      marks.all.contains("call 0 started") ? true : nil
    }
    #expect(started == true)
    work.cancel()
    let outcome = await finishing(within: .seconds(30)) { try await work.value }
    // Ended, and by the cancelling: not done as if nothing happened.
    guard case .failure(let error)? = outcome else {
      Issue.record("the step's work wasn't cancelled: \(String(describing: outcome))")
      return
    }
    #expect(error is CancellationError, "\(error)")
    #expect(marks.all == ["call 0 started", "call 0 cancelled"])
  }

  /// @see docs/extensions/extension-protocol.md § "The handler's requests" - a code
  /// instruction's trigger may be sent while another request waits for its answer
  @Test func aTriggerWhileACallWaitsIsAnswered() async throws {
    let marks = CallMarks()
    let (folder, outcome) = try await Self.run(
      #"""
      read -r execute <&3
      rest=${execute#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '\#(Self.callLine)\n' c1 >&3
      printf '%s\n' '{"type":"request","id":"t1","action":"trigger","signal":"progress","data":{}}' >&3
      read -r first <&3
      printf '%s\n' "$first" >> "$marks"
      read -r second <&3
      printf '%s\n' "$second" >> "$marks"
      printf '{"type":"response","id":"%s"}\n' "$id" >&3
      while read -r line <&3; do :; done

      """#, calls: 1, signals: ["progress": ["type": "object"]],
      runCallIn: { Self.callLastingUntilAnswered(marks, folder: $0) })
    defer { try? FileManager.default.removeItem(at: folder) }
    let answered = HandlerProcessTests.marks(in: folder)
    #expect(answered.contains(#""id":"t1""#) && !answered.contains("error"))
    #expect(marks.all == ["call 0 started", "call 0 finished"])
    #expect(succeeded(outcome) != nil)
  }
}
