import Foundation
import Testing

/// The `hash/` fixtures, through `wrappa hash`: it prints what `expected.txt` holds.
/// (The library's own run of them, Tests/WrappaTests/HashFixtureTests.swift, makes their
/// times and extended attributes too; this makes the names, contents, modes and links.)
@Suite struct HashTests {
  static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Tests/Fixtures/hash", directoryHint: .isDirectory)

  /// Every case; a folder that can't be read fails, rather than giving no cases.
  static var cases: [String] {
    get throws {
      try FileManager.default.contentsOfDirectory(atPath: fixtures.path(percentEncoded: false))
        .filter { !$0.hasPrefix(".") }.sorted()
    }
  }

  @Test func theCasesAreFound() throws {
    #expect(try Self.cases.count > 10)
  }

  /// @see docs/cli/hash.md § "wrappa hash"
  @Test(arguments: try cases)
  func printsTheChecksum(name: String) async throws {
    let folder = Self.fixtures.appending(path: name)
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-cli-hash-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    try Self.makeTree(Data(contentsOf: folder.appending(path: "tree.json")), in: root)
    let info =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: folder.appending(path: "case.json"))) as? [String: Any]
    let path = try #require(info?["path"] as? String)
    let ran = try await runWrappa(["hash", path], in: root)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(
      ran.output
        == (try String(contentsOf: folder.appending(path: "expected.txt"), encoding: .utf8)))
  }

  /// @see docs/cli/hash.md § "wrappa hash" - it exits non-zero if it can't read all of it.
  @Test func failsForAPathThatIsntThere() async throws {
    let ran = try await runWrappa(["hash", "/nonexistent/wrappa-hash"], in: nil)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("error: "))
  }

  static func makeTree(_ data: Data, in root: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    let tree = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    var folderModes: [(String, Int)] = []
    for entry in tree?["entries"] as? [[String: Any]] ?? [] {
      let path = root.path(percentEncoded: false) + "/" + (entry["path"] as? String ?? "")
      try manager.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
      let mode = (entry["mode"] as? String).flatMap { Int($0, radix: 8) }
      switch entry["type"] as? String {
      case "file":
        let contents = Data((entry["contents"] as? String ?? "").utf8)
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        _ = contents.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        close(descriptor)
        let executable = entry["executable"] as? Bool == true
        chmod(path, mode_t(mode ?? (executable ? 0o755 : 0o644)))
      case "folder":
        mkdir(path, 0o755)
        if let mode { folderModes.append((path, mode)) }
      case "link":
        symlink(entry["target"] as? String ?? "", path)
      default: break
      }
    }
    for (path, mode) in folderModes.reversed() { chmod(path, mode_t(mode)) }
  }
}
