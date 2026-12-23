import Foundation
import Testing
import WrappaExtensionKit

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// @see docs/isolation.md § "RUN's sandbox"
@Suite struct SandboxTests {
  let root: URL
  let tree: URL
  let temporary: URL

  init() throws {
    root =
      testTemporaryDirectory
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
      containment: root.appending(path: "containment", directoryHint: .isDirectory)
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
    // (docs/internals/sandbox-and-processes.md § "A step's profile").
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

/// @see docs/isolation.md § "The Mac's own system files" - not `/usr/local`.
@Test func usrLocalIsNotTheMacsOwn() {
  #expect(
    SandboxProfile(readWrite: []).text.contains(
      "(deny file-read* file-test-existence process-exec (subpath \"/usr/local\"))"))
}

/// @see docs/isolation.md § "RUN's sandbox" - it may read what the build may read outside
/// the app: its allowed paths.
@Test func aRunMayReadTheAllowedPaths() async throws {
  let root =
    testTemporaryDirectory
    .appending(path: "wrappa-allowed-\(UUID().uuidString)", directoryHint: .isDirectory)
  defer { try? FileManager.default.removeItem(at: root) }
  let allowed = root.appending(path: "allowed", directoryHint: .isDirectory)
  let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
  let temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
  for folder in [allowed, contents, temporary] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }
  try "secret".write(to: allowed.appending(path: "f"), atomically: true, encoding: .utf8)
  let context = BuildStepContext(
    contents: contents, access: Access(paths: [allowed.path]), temporary: temporary
  ) { _, _ in }
  let status = try await context.runProgram(
    "/bin/sh", arguments: ["-c", "cat '\(allowed.path)/f' > copied"],
    environment: ["PATH": "/usr/bin:/bin"])
  #expect(status == 0)
}
