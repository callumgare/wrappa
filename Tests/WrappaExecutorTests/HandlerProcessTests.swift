import Foundation
import Testing
import WrappaTestSupport

// The process transport's own tests: starting a handler with descriptor 3, ending it, a
// call answered while execute waits, the pool, artifact bundles (`HandlerProcess`,
// `HandlerClient`, `HandlerPool`, `ArtifactBundle`). Each handler is a `/bin/sh` script, run
// unsandboxed (as at launch), so it can leave marks in a test folder.
@testable import WrappaCoreInstructions
@testable import WrappaExecutor
@testable import WrappaExtensionKit

@Suite struct HandlerProcessTests {
  /// A test folder, and a handler script in it.
  static func handler(_ body: String) throws -> (folder: URL, script: URL) {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-handler-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let script = folder.appending(path: "handler.sh")
    try
      (#"""
    #!/bin/sh
    marks="${0%/*}/marks"
    read -r hello <&3
    printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3

    """# + body).write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    return (folder, script)
  }

  static func marks(in folder: URL) -> String {
    (try? String(contentsOf: folder.appending(path: "marks"), encoding: .utf8)) ?? ""
  }

  /// The process whose pid a handler wrote to a file, while it's alive: one killed
  /// through it once the test is done is never another process given the pid since.
  static func recorded(_ file: URL) -> ProcessIdentity? {
    guard let text = try? String(contentsOf: file, encoding: .utf8),
      let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    return ProcessIdentity(pid)
  }

  // M5a: a handler process started unsandboxed, as the launcher starts one, its output
  // given to `log` a line at a time.
  static func start(_ script: URL, log: @escaping @Sendable (String) -> Void = { _ in })
    async throws -> HandlerProcess
  {
    try await HandlerProcess.start(
      implementation: .executable(script), sandbox: nil, environment: [:], log: log,
      helloTimeLimit: testHelloTimeLimit)
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - the file that
  /// runs is hashed again each time a process of it starts: one that isn't the file it
  /// was read as doesn't run
  /// @see docs/extensions/extension-protocol.md § "Processes" - `hello` must be answered
  /// within a minute, as each asking action
  @Test func aHandlerHasAMinuteToAnswerHello() {
    #expect(HandlerProcess.helloTimeLimit == .seconds(60))
  }

  @Test func aHandlerChangedSinceItWasReadDoesntStart() async throws {
    let (folder, script) = try Self.handler("echo started >> \"$marks\"\n")
    defer { try? FileManager.default.removeItem(at: folder) }
    var implementation = HandlerImplementation.executable(script)
    implementation.runs = try Checksum.ofSynchronously(script).description
    try "#!/bin/sh\necho changed >> \"${0%/*}/marks\"\n".write(
      to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    await #expect(throws: HandlerFailure.self) {
      try await HandlerProcess.start(
        implementation: implementation, sandbox: nil, environment: [:], log: { _ in },
        helloTimeLimit: testHelloTimeLimit)
    }
    #expect(Self.marks(in: folder).isEmpty)
  }

  /// @see docs/implementation-notes.md § "A handler's socket" - the handler's exit ends
  /// it, not end-of-file
  @Test func endsAtItsExitWhileAGrandchildHoldsDescriptor3() async throws {
    let (folder, script) = try Self.handler(
      #"""
      /bin/sleep 60 &
      printf '%s\n' $! > "${0%/*}/grandchild"
      exit 0

      """#)
    var grandchild: ProcessIdentity?
    defer {
      grandchild?.signal(SIGKILL)
      try? FileManager.default.removeItem(at: folder)
    }
    let process = try await Self.start(script)
    let started = ContinuousClock.now
    let status = await process.ended
    grandchild = Self.recorded(folder.appending(path: "grandchild"))
    // The grandchild sleeps for a minute with descriptor 3 open: waiting for end-of-file
    // would take that long.
    #expect(ContinuousClock.now - started < .seconds(20))
    #expect(status == .exited(0))
  }

  /// @see docs/implementation-notes.md § "A handler's socket" - spawned with
  /// `POSIX_SPAWN_SETSIGDEF`, a handler writing after wrappa has closed gets `SIGPIPE`
  @Test func aHandlerWritingAfterWrappaClosedGetsSIGPIPE() async throws {
    let (folder, script) = try Self.handler(
      #"""
      while read -r line <&3; do :; done
      printf 'closed\n' >> "$marks"
      printf '%s\n' '{"type":"response","id":"late"}' >&3
      printf 'survived\n' >> "$marks"

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Self.start(script)
    await process.closeChannel()
    let status = await process.ended
    #expect(status == .signalled(SIGPIPE))
    #expect(Self.marks(in: folder) == "closed\n")
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - wrappa ends a process by
  /// closing its end of descriptor 3, then `SIGTERM`, then `SIGKILL`
  @Test func endingOneThatExitsAtTheEndNeedsNoSignal() async throws {
    let (folder, script) = try Self.handler(
      #"""
      trap 'printf "TERM\n" >> "$marks"; exit 143' TERM
      while read -r line <&3; do :; done
      exit 0

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Self.start(script)
    let status = await process.end(grace: .seconds(5))
    #expect(status == .exited(0))
    #expect(!Self.marks(in: folder).contains("TERM"))
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - wrappa ends a process by
  /// closing its end of descriptor 3, then `SIGTERM`, then `SIGKILL`
  @Test func endingOneThatIgnoresTheEndTerminatesThenKillsIt() async throws {
    let (folder, script) = try Self.handler(
      #"""
      trap 'printf "TERM\n" >> "$marks"' TERM
      while read -r line <&3; do :; done
      printf 'closed\n' >> "$marks"
      while :; do /bin/sleep 1; done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Self.start(script)
    // The grace before SIGKILL, ten seconds, shortened for the test.
    let status = await process.end(grace: .seconds(2))
    #expect(status == .signalled(SIGKILL))
    #expect(Self.marks(in: folder).hasPrefix("closed\nTERM\n"))
  }

  /// @see docs/extensions/extension-protocol.md § "The handler's requests" - a handler's
  /// `call` while wrappa waits for its `execute`
  @Test func answersAHandlersCallWhileItsExecuteWaits() async throws {
    let (folder, script) = try Self.handler(
      #"""
      read -r execute <&3
      rest=${execute#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '%s\n' '{"type":"request","id":"c1","action":"call","instruction":"RUN","options":[],"arguments":["true"]}' >&3
      read -r answer <&3
      printf '%s\n' "$answer" >> "$marks"
      printf '{"type":"response","id":"%s"}\n' "$id" >&3
      while read -r line <&3; do :; done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Self.start(script)
    let client = HandlerClient(process: process)
    let responder = RecordingResponder()
    let response = try await client.work(
      provider: "instruction", action: "execute", phase: "build", name: "INSTALL-FONTS",
      properties: ["input": [:], "tree": "/nowhere", "temp": "/nowhere", "granted": [:]],
      responder: responder)
    #expect(response["error"] == nil)
    #expect(responder.calls == [["instruction": "RUN", "options": [], "arguments": ["true"]]])
    #expect(Self.marks(in: folder).contains(#""ok":true"#))
    _ = await process.end(grace: .seconds(5))
  }

  /// @see docs/extensions/extension-protocol.md § "Watching" - `unwatch` is sent to the
  /// process still handling the `watch`, so a watch's id, which its `unwatch` names, is
  /// only given once the `watch` is written: an `unwatch` never goes ahead of it
  @Test func aRequestsIDIsGivenOnlyOnceItsWritten() async throws {
    let (folder, script) = try Self.handler(
      #"""
      while read -r request <&3; do
        rest=${request#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
        printf '{"type":"response","id":"%s"}\n' "$id" >&3
      done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Self.start(script)
    let seen = Locked<[Bool]>([])
    for _ in 0..<20 {
      _ = try await process.send(
        provider: .watchable, action: "watch", phase: .build, name: "PORT-OPEN",
        properties: ["arguments": [], "context": [:]],
        assigned: { id in
          // Answered already, it was written; otherwise it's marked written.
          let written = process.lock.withLock { process.pending[id].map(\.written) ?? true }
          seen.update { $0.append(written) }
        })
    }
    #expect(seen.get().count == 20)
    #expect(seen.get().allSatisfy { $0 })
    _ = await process.end(grace: .seconds(5))
  }

  @Test func aLineOverSixtyFourMebibytesIsAProtocolError() async throws {
    let (folder, script) = try Self.handler(
      #"""
      read -r request <&3
      /usr/bin/head -c 67108865 /dev/zero | /usr/bin/tr '\0' a >&3
      printf '\n' >&3
      while read -r line <&3; do :; done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try await Self.start(script)
    let client = HandlerClient(process: process)
    await #expect(throws: HandlerProtocolError.self) {
      _ = try await client.ask(
        provider: "instruction", action: "signature", phase: "lint", name: "INSTALL-FONTS",
        properties: [:])
    }
    _ = await process.end(grace: .seconds(5))
  }

  /// @see docs/extensions/extension-protocol.md § "Processes" - a process waits for its
  /// next request once it's answered one
  @Test func thePoolAsksOneProcessWhileItLives() async throws {
    let (folder, script) = try Self.handler(
      #"""
      while read -r line <&3; do
        rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
        printf '{"type":"response","id":"%s","signature":{}}\n' "$id" >&3
      done

      """#)
    defer { try? FileManager.default.removeItem(at: folder) }
    let starts = StartCounter()
    let pool = HandlerPool(start: { implementation, _ in
      starts.increment()
      return try await HandlerProcess.start(
        implementation: implementation, sandbox: nil, environment: [:], log: { _ in },
        helloTimeLimit: testHelloTimeLimit)
    })
    for name in ["INSTALL-FONTS", "GREET", "SET-RESOLUTION"] {
      _ = try await pool.ask(
        .executable(script), sandbox: .planning, provider: "instruction", action: "signature",
        phase: "lint", name: name, properties: [:])
    }
    #expect(starts.value == 1)
    await pool.close()
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - an artifact
  /// bundle's variant for this Mac
  @Test(arguments: [("arm64", "tool/arm64/tool"), ("x86_64", "tool/x86_64/tool")])
  func anArtifactBundleGivesTheVariantForThisMac(arch: String, path: String) throws {
    let info = #"""
      {"schemaVersion": "1.0", "artifacts": {"tool": {"type": "executable", "version": "1.0.0",
        "variants": [{"path": "tool/arm64/tool", "supportedTriples": ["arm64-apple-macosx"]},
                     {"path": "tool/x86_64/tool", "supportedTriples": ["x86_64-apple-macosx"]}]}}}
      """#
    let bundle = try ArtifactBundle(infoJSON: Data(info.utf8))
    #expect(try bundle.executable(forArch: arch) == path)
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - other than one
  /// artifact, of type `executable`, or no variant for this Mac, fails
  @Test(arguments: [
    #"{"schemaVersion": "1.0", "artifacts": {}}"#,
    #"{"schemaVersion": "1.0", "artifacts": {"a": {"type": "executable", "variants": [{"path": "a", "supportedTriples": ["arm64-apple-macosx"]}]}, "b": {"type": "executable", "variants": [{"path": "b", "supportedTriples": ["arm64-apple-macosx"]}]}}}"#,
    #"{"schemaVersion": "1.0", "artifacts": {"a": {"type": "staticLibrary", "variants": [{"path": "a", "supportedTriples": ["arm64-apple-macosx"]}]}}}"#,
    #"{"schemaVersion": "1.0", "artifacts": {"a": {"type": "executable", "variants": [{"path": "a", "supportedTriples": ["x86_64-apple-macosx"]}]}}}"#,
  ])
  func anArtifactBundleWithoutOneUsableExecutableIsRefused(info: String) throws {
    #expect(throws: (any Error).self) {
      _ = try ArtifactBundle(infoJSON: Data(info.utf8)).executable(forArch: "arm64")
    }
  }
}

/// What answered a handler's own requests, recorded.
final class RecordingResponder: HandlerResponder, @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [WrappaExtensionKit.JSONValue] = []

  var calls: [WrappaExtensionKit.JSONValue] { lock.withLock { recorded } }

  func call(
    instruction: String, options: WrappaExtensionKit.JSONValue,
    arguments: WrappaExtensionKit.JSONValue
  ) async throws -> WrappaExtensionKit.JSONValue {
    lock.withLock {
      recorded.append([
        "instruction": .string(instruction), "options": options, "arguments": arguments,
      ])
    }
    return ["ok": true]
  }
}

final class StartCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var value: Int { lock.withLock { count } }
  func increment() { lock.withLock { count += 1 } }
}
