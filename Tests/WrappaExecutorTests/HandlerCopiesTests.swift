import Foundation
import Testing
import WrappaTestSupport

// Pinned handlers' private copies (`HandlerCopies`): a bundle and two names with one
// checksum can be copied, a copy can't keep a link leading out of it, and a folder left by
// a wrappa that's gone is swept (M5a's second review).
@testable import WrappaCoreInstructions
@testable import WrappaExecutor
@testable import WrappaExtensionKit

@Suite struct HandlerCopiesTests {
  typealias Script = HandlerProcessTests

  /// A handler answering each `signature` with `from`.
  static let answering = #"""
    while read -r line <&3; do
      rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf '{"type":"response","id":"%s","signature":{"from":"%s"}}\n' "$id" "${0##*/}" >&3
    done

    """#

  /// An artifact bundle in `folder` whose variants are both `script`, and links of `links`
  /// (a name in it, and its target).
  static func bundle(in folder: URL, script: URL, links: [(String, String)] = []) throws
    -> URL
  {
    let bundle = folder.appending(path: "tool.artifactbundle", directoryHint: .isDirectory)
    for arch in ["arm64", "x86_64"] {
      let variant = bundle.appending(path: "tool/\(arch)")
      try FileManager.default.createDirectory(at: variant, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: script, to: variant.appending(path: "tool"))
    }
    try #"""
    {"schemaVersion": "1.0", "artifacts": {"tool": {"type": "executable", "version": "1.0.0",
      "variants": [{"path": "tool/arm64/tool", "supportedTriples": ["arm64-apple-macosx"]},
                   {"path": "tool/x86_64/tool", "supportedTriples": ["x86_64-apple-macosx"]}]}}}
    """#.write(to: bundle.appending(path: "info.json"), atomically: true, encoding: .utf8)
    for (name, target) in links {
      try FileManager.default.createSymbolicLink(
        atPath: bundle.appending(path: name).path(percentEncoded: false),
        withDestinationPath: target)
    }
    return bundle
  }

  static func read(_ path: URL, copies: HandlerCopies) throws -> HandlerImplementation {
    let checksum = try Checksum.ofSynchronously(path).description
    return try HandlerImplementation.read(
      path: path.path(percentEncoded: false), checksum: checksum,
      folder: path.deletingLastPathComponent(), access: Access(), arch: "arm64", searchPath: [],
      copies: copies)
  }

  static func signature(_ implementation: HandlerImplementation) async throws -> String? {
    let process = try await HandlerProcess.start(
      implementation: implementation, sandbox: nil, environment: [:], log: { _ in },
      helloTimeLimit: testHelloTimeLimit)
    defer { Task { await process.end(grace: .seconds(5)) } }
    let answer = try await HandlerClient(process: process, timeLimit: .seconds(60)).ask(
      provider: "instruction", action: "signature", phase: "lint", name: "INSTALL-FONTS",
      properties: [:])
    return answer["signature"]?["from"]?.stringValue
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - a bundle is copied
  /// whole
  @Test func aPinnedArtifactBundleRunsFromItsCopy() async throws {
    let (folder, script) = try Script.handler(Self.answering)
    defer { try? FileManager.default.removeItem(at: folder) }
    let bundle = try Self.bundle(in: folder, script: script, links: [("current", "tool/arm64")])
    let copies = HandlerCopies()
    let implementation = try Self.read(bundle, copies: copies)
    #expect(implementation.program.path.hasPrefix(copies.folder.path))
    #expect(try await Self.signature(implementation) == "tool")
    // A link inside it is kept as a link.
    let copied = implementation.program.deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    #expect(
      (try? FileManager.default.destinationOfSymbolicLink(
        atPath: copied.appending(path: "current").path(percentEncoded: false)))
        == "tool/arm64")
    // Read again, the kept copy is used.
    #expect(try Self.read(bundle, copies: copies).program == implementation.program)
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - a pinned one is
  /// copied into a folder of wrappa's own
  @Test func twoNamesWithOneChecksumAreBothCopied() async throws {
    let (folder, script) = try Script.handler(Self.answering)
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = folder.appending(path: "a.sh")
    let second = folder.appending(path: "b.sh")
    try FileManager.default.copyItem(at: script, to: first)
    try FileManager.default.copyItem(at: script, to: second)
    let copies = HandlerCopies()
    let a = try Self.read(first, copies: copies)
    let b = try Self.read(second, copies: copies)
    #expect(a.program.lastPathComponent == "a.sh")
    #expect(b.program.lastPathComponent == "b.sh")
    #expect(try await Self.signature(a) == "a.sh")
    #expect(try await Self.signature(b) == "b.sh")
  }

  // M5a's second review: two operations can copy one handler at once; each gets the copy.
  @Test func oneHandlerCopiedFromSeveralThreadsAtOnce() async throws {
    let (folder, script) = try Script.handler(Self.answering)
    defer { try? FileManager.default.removeItem(at: folder) }
    let bundle = try Self.bundle(in: folder, script: script)
    let copies = HandlerCopies()
    let programs = try await withThrowingTaskGroup(of: URL.self) { group in
      for index in 0..<16 {
        let path = index.isMultiple(of: 2) ? bundle : script
        group.addTask {
          try await Task.detached { try Self.read(path, copies: copies) }.value.program
        }
      }
      return try await group.reduce(into: Set<URL>()) { $0.insert($1) }
    }
    #expect(programs.count == 2)
    for program in programs {
      #expect(FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false)))
    }
    // Nothing is left half made.
    let left = try FileManager.default.contentsOfDirectory(atPath: copies.folder.path)
    #expect(!left.contains { $0.hasPrefix("making-") })
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - a pinned bundle
  /// with a symlink leading out of it is refused
  @Test(arguments: ["../outside", "/etc/hosts", "tool/../../outside", "loop/../../.."])
  func aPinnedBundleWithALinkLeavingItIsRefused(target: String) throws {
    let (folder, script) = try Script.handler(Self.answering)
    defer { try? FileManager.default.removeItem(at: folder) }
    // `loop` leads two folders down; `..` three times from it climbs out.
    let bundle = try Self.bundle(
      in: folder, script: script, links: [("loop", "tool/arm64"), ("leaves", target)])
    do {
      _ = try Self.read(bundle, copies: HandlerCopies())
      Issue.record("expected the bundle to be refused")
    } catch let failure as HandlerFailure {
      #expect(failure.check == "handler-unusable")
      #expect(failure.message.contains("leaves"))
    }
  }

  @Test func aLinkThroughALinkInsideIsFollowedAsItWouldBe() {
    // `loop/..` is `tool`, as `loop` is `tool/arm64`: inside.
    #expect(Self.leavesCase(["loop": "tool/arm64", "up": "loop/../x86_64"]) == nil)
    // `loop/../../..` is out.
    #expect(Self.leavesCase(["loop": "tool/arm64", "up": "loop/../../.."]) == "up")
  }

  /// Which link of `links`, made in a folder holding `tool/arm64` and `tool/x86_64`,
  /// leads out of it.
  static func leavesCase(_ links: [String: String]) -> String? {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-links-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    for arch in ["arm64", "x86_64"] {
      try? FileManager.default.createDirectory(
        at: folder.appending(path: "tool/\(arch)"), withIntermediateDirectories: true)
    }
    for (name, target) in links {
      try? FileManager.default.createSymbolicLink(
        atPath: folder.appending(path: name).path(percentEncoded: false),
        withDestinationPath: target)
    }
    return HandlerCopies.linkLeaving(folder)
  }

  /// @see docs/implementation-notes.md § "A handler's socket" - a folder left by a wrappa
  /// that's gone is removed by a later one
  @Test func aFolderLeftByAWrappaThatsGoneIsSwept() throws {
    let parent = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-sweep-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: parent) }
    let dead = try #require(
      (1..<99_000).reversed().lazy.map { pid_t($0) }.first { kill($0, 0) == -1 && errno == ESRCH })
    let later = Date() + 2 * HandlerCopies.staleAge
    func make(_ name: String, modified: Date? = nil) throws -> URL {
      let folder = parent.appending(path: name, directoryHint: .isDirectory)
      let inner = folder.appending(path: "abc", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
      try "x".write(to: inner.appending(path: "tool"), atomically: true, encoding: .utf8)
      // Read-only, as a copy is.
      chmod(inner.path(percentEncoded: false), 0o500)
      if let modified {
        try FileManager.default.setAttributes(
          [.modificationDate: modified], ofItemAtPath: folder.path(percentEncoded: false))
      }
      return folder
    }
    let stale = try make("wrappa-handlers-\(dead)-\(UUID().uuidString)")
    let ours = try make("wrappa-handlers-\(getpid())-\(UUID().uuidString)")
    let fresh = try make("wrappa-handlers-\(dead)-\(UUID().uuidString)", modified: later - 60)
    // Starting with a letter, so a UUID that begins with 8 digits isn't read as a pid.
    let unnamed = try make("wrappa-handlers-x\(UUID().uuidString)")
    defer {
      for folder in [ours, fresh, unnamed] {
        chmod(folder.appending(path: "abc").path(percentEncoded: false), 0o700)
      }
    }
    HandlerCopies.sweep(parent, now: later)
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    #expect(!exists(stale))
    #expect(exists(ours))
    #expect(exists(fresh))
    #expect(exists(unnamed))
  }
}
