import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

// How long a `Wrappa`'s handler processes live: an operation's pool is closed as the
// operation ends, and the hooks' pool when the `Wrappa` is let go of (M5a review).
@testable import Wrappa
@testable import WrappaCoreInstructions
@testable import WrappaExecutor

@Suite struct HandlerHostTests {
  /// A handler answering every request, logging its pid first.
  static func handler() throws -> (folder: URL, script: URL) {
    let folder = try temporaryFolder("handler-host")
    let script = folder.appending(path: "handler.sh")
    try
      (#"""
    #!/bin/sh
    printf 'pid %s\n' $$ >&2
    read -r hello <&3
    printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
    while read -r line <&3; do
      rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '{"type":"response","id":"%s","signature":{}}\n' "$id" >&3
    done

    """#).write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    return (folder, script)
  }

  /// A `Wrappa` over caches it never makes, its handlers' pids (which they log) in `pids`.
  static func wrappa(_ pids: Pids) throws -> Wrappa {
    let caches = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-host-\(UUID().uuidString)", directoryHint: .isDirectory)
    return try Wrappa(
      configuration: .init(
        caches: .isolated(at: caches),
        log: { entry in
          if let range = entry.message.range(of: ": pid "),
            let pid = Int32(entry.message[range.upperBound...])
          {
            pids.add(pid)
          }
        }))
  }

  /// Waits for a condition, polling; false at the backstop.
  static func eventually(_ backstop: Duration = .seconds(60), _ condition: () -> Bool) async
    -> Bool
  {
    let deadline = ContinuousClock.now + backstop
    while ContinuousClock.now < deadline {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
  }

  static func pid(_ pids: Pids) async -> pid_t? {
    _ = await eventually { pids.first != nil }
    return pids.first
  }

  static func isAlive(_ pid: pid_t) -> Bool { ProcessTableScan.facts(of: pid) != nil }

  // M5a review: no handler process outlives the operation that started it, however long
  // its `Wrappa` lives.
  @Test func anOperationEndsItsHandlersAsItEnds() async throws {
    let (folder, script) = try Self.handler()
    defer { FixtureTree.remove(folder) }
    let pids = Pids()
    let wrappa = try Self.wrappa(pids)
    let pid = try await wrappa.handlers.operation { asking in
      _ = try await asking.ask(
        .executable(script), provider: "instruction", action: "signature", phase: "lint",
        name: "INSTALL-FONTS", properties: [:])
      return try #require(await Self.pid(pids))
    }
    // Ended by the time the operation returns.
    #expect(!Self.isAlive(pid))
  }

  // M5a review: a `Wrappa` let go of with its hooks' handler processes running ends them.
  @Test func lettingGoOfAWrappaEndsItsHandlers() async throws {
    let (folder, script) = try Self.handler()
    defer { FixtureTree.remove(folder) }
    let pids = Pids()
    var wrappa: Wrappa? = try Self.wrappa(pids)
    let copies = try #require(wrappa?.handlers.copies.folder)
    _ = try await wrappa?.handlerAsking.ask(
      .executable(script), provider: "instruction", action: "signature", phase: "lint",
      name: "INSTALL-FONTS", properties: [:])
    let pid = try #require(await Self.pid(pids))
    #expect(Self.isAlive(pid))
    wrappa = nil
    #expect(await Self.eventually { !Self.isAlive(pid) })
    #expect(!FileManager.default.fileExists(atPath: copies.path(percentEncoded: false)))
  }

  // M5a's second review: the copies pinned handlers run from were removed as the
  // `Wrappa` was let go of, while its handlers were still being ended.
  @Test func aPinnedHandlersCopyIsRemovedOnlyOnceItsProcessHasEnded() async throws {
    let folder = try temporaryFolder("handler-host")
    defer { FixtureTree.remove(folder) }
    let script = folder.appending(path: "handler.sh")
    // A moment to exit once its end closes, so a copy removed under it is seen.
    try
      (#"""
    #!/bin/sh
    printf 'pid %s\n' $$ >&2
    read -r hello <&3
    printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
    while read -r line <&3; do
      rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '{"type":"response","id":"%s","signature":{}}\n' "$id" >&3
    done
    /bin/sleep 1

    """#).write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    let pids = Pids()
    var wrappa: Wrappa? = try Self.wrappa(pids)
    // The test holds no reference to the copies: the `Wrappa` is their only owner.
    let (copiesFolder, implementation) = try { () throws -> (URL, HandlerImplementation) in
      let copies = try #require(wrappa?.handlers.copies)
      return (
        copies.folder,
        try HandlerImplementation.read(
          path: script.path(percentEncoded: false),
          checksum: try Checksum.ofSynchronously(script).description, folder: folder,
          access: WrappaExtensionKit.Access(), arch: "arm64", searchPath: [], copies: copies)
      )
    }()
    _ = try await wrappa?.handlerAsking.ask(
      implementation, provider: "instruction", action: "signature", phase: "lint",
      name: "INSTALL-FONTS", properties: [:])
    let pid = try #require(await Self.pid(pids))
    wrappa = nil
    #expect(
      await Self.eventually {
        !FileManager.default.fileExists(atPath: copiesFolder.path(percentEncoded: false))
      })
    // Its process had ended by the time its copy was removed.
    #expect(!Self.isAlive(pid))
  }
}

/// Pids, as handlers log them.
final class Pids: @unchecked Sendable {
  private let lock = NSLock()
  private var pids: [pid_t] = []
  var first: pid_t? { lock.withLock { pids.first } }
  func add(_ pid: pid_t) { lock.withLock { pids.append(pid) } }
}
