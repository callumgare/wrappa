import Foundation
import Testing

@testable import WrappaExecutor

/// @see docs/isolation.md § "RUN's sandbox"
@Suite struct SandboxTests {
  let root: URL
  let tree: URL
  let temporary: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-sandbox-\(UUID().uuidString)", directoryHint: .isDirectory)
    tree = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
  }

  func run(_ command: String, network: Bool = false) async throws -> (Int32, [String]) {
    let lines = Lines()
    let status = try await ProgramRunner.run(
      "/bin/sh", arguments: ["-c", command],
      environment: ["PATH": "/usr/bin:/bin", "HOME": temporary.path, "TMPDIR": temporary.path],
      workingDirectory: tree,
      sandbox: SandboxProfile(
        readWrite: [tree.deletingLastPathComponent(), temporary], network: network),
      temporaryFolder: temporary
    ) { _, line in lines.append(line) }
    return (status, lines.all)
  }

  @Test func theStepMayWriteTheAppAndItsTemporaryFolder() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let (status, _) = try await run("echo x > inside && echo y > ../Top && echo z > \"$TMPDIR/t\"")
    #expect(status == 0)
    #expect(FileManager.default.fileExists(atPath: tree.appending(path: "inside").path))
  }

  @Test func nothingElseMayBeWritten() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let outside = root.appending(path: "outside")
    let (status, _) = try await run("echo x > '\(outside.path)'")
    #expect(status != 0)
    #expect(!FileManager.default.fileExists(atPath: outside.path))
  }

  @Test func thePersonsFilesCantBeRead() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let (status, _) = try await run("ls ~/Library > /dev/null")
    #expect(status != 0)
  }

  @Test func itsOutputIsHandedOnALineAtATime() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let (status, lines) = try await run("echo one; echo two >&2; printf three")
    #expect(status == 0)
    #expect(Set(lines) == ["one", "two", "three"])
  }

  @Test func theNetworkIsOffUnlessAsked() {
    #expect(!SandboxProfile(readWrite: []).text.contains("network-outbound"))
    let on = SandboxProfile(readWrite: [], network: true).text
    #expect(on.contains("network-outbound"))
    // HTTPS fails its certificate checks without it
    // (docs/implementation-notes.md § "A step's sandbox profile").
    #expect(on.contains("com.apple.TrustEvaluationAgent"))
  }

  @Test func thePathsAreTheRealOnes() {
    let text = SandboxProfile(readWrite: [URL(fileURLWithPath: "/var/folders")]).text
    #expect(text.contains("(subpath \"/private/var/folders\")"))
  }
}

final class Lines: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []
  func append(_ line: String) { lock.withLock { lines.append(line) } }
  var all: [String] { lock.withLock { lines } }
}
