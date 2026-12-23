import CryptoKit
import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for the checksum `ADD --checksum` takes and `wrappa hash` prints
/// (Tests/Fixtures/hash; each case cites its requirement): a tree made from `tree.json`,
/// hashed at the case's `path`, against `expected.txt`.
@Suite struct HashFixtureTests {
  /// The tree a case describes, made in a folder of its own.
  static func makeTree(_ fixture: FixtureCase) throws -> URL {
    let root = try temporaryFolder("hash").appending(path: "tree", directoryHint: .isDirectory)
    try FixtureTree.make(
      WrappaTestSupport.JSONValue(data: Data(contentsOf: fixture.file("tree.json"))), in: root)
    return root
  }

  static func caseField(_ fixture: FixtureCase, _ name: String) throws -> String? {
    let json = try WrappaTestSupport.JSONValue(data: Data(contentsOf: fixture.file("case.json")))
    if case .object(let fields) = json, case .string(let value)? = fields[name] { return value }
    return nil
  }

  @Test(.timeLimit(.minutes(5)), arguments: try FixtureCase.all(in: "hash"))
  func hashesAsTheSpecSays(fixture: FixtureCase) async throws {
    let root = try Self.makeTree(fixture)
    defer { FixtureTree.remove(root.deletingLastPathComponent()) }
    let path = try #require(try Self.caseField(fixture, "path"))
    let expected = try fixture.text("expected.txt")
    let checksum = try await Checksum.of(root.appending(path: path))
    #expect("\(checksum)\n" == expected)
  }

  /// Each vector is a NAR written out byte by byte here, as the format page gives it, so
  /// the checksum is the NAR's and not only what the fixtures happen to say.
  /// @see docs/wrapp/instructions/add.md § "ADD" - the folder checksum is Nix's NAR hash.
  @Test(.timeLimit(.minutes(5)), arguments: try FixtureCase.all(in: "hash"))
  func eachFolderIsItsNARHashed(fixture: FixtureCase) throws {
    let root = try Self.makeTree(fixture)
    defer { FixtureTree.remove(root.deletingLastPathComponent()) }
    let path = try #require(try Self.caseField(fixture, "path"))
    let given = Access.realPath(root.appending(path: path))
    var isFolder: ObjCBool = false
    FileManager.default.fileExists(
      atPath: given.path(percentEncoded: false), isDirectory: &isFolder)
    guard isFolder.boolValue else { return }
    let nar = try ByteNAR.archive(given.path(percentEncoded: false))
    let hex = SHA256.hash(data: nar).map { String(format: "%02x", $0) }.joined()
    #expect("sha256:\(hex)\n" == (try fixture.text("expected.txt")))
  }

  /// Where Nix is installed, `nix-hash --type sha256` agrees.
  /// @see docs/wrapp/instructions/add.md § "ADD" - as does `nix-hash --type sha256 <path>`.
  @Test(
    .enabled(if: nixHash != nil, "nix-hash isn't installed"),
    arguments: try FixtureCase.all(in: "hash"))
  func nixHashAgrees(fixture: FixtureCase) async throws {
    let root = try Self.makeTree(fixture)
    defer { FixtureTree.remove(root.deletingLastPathComponent()) }
    let path = try #require(
      try Self.caseField(fixture, "nix-hash-path") ?? Self.caseField(fixture, "path"))
    let target = root.appending(path: path)
    var isFolder: ObjCBool = false
    FileManager.default.fileExists(
      atPath: target.path(percentEncoded: false), isDirectory: &isFolder)
    let arguments =
      isFolder.boolValue
      ? ["--type", "sha256", target.path(percentEncoded: false)]
      : ["--type", "sha256", "--flat", target.path(percentEncoded: false)]
    let result = try await runProgram(nixHash!, arguments)
    #expect("sha256:" + result.output == (try fixture.text("expected.txt")))
  }
}

let nixHash: String? = [
  "/nix/var/nix/profiles/default/bin/nix-hash", "/run/current-system/sw/bin/nix-hash",
]
.first { FileManager.default.isExecutableFile(atPath: $0) }

/// A NAR, written whole into memory, as simply as the format allows: for checking
/// wrappa's streamed one.
enum ByteNAR {
  static func archive(_ path: String) throws -> Data {
    var data = Data()
    str(&data, Array("nix-archive-1".utf8))
    try node(&data, path)
    return data
  }

  static func str(_ data: inout Data, _ bytes: [UInt8]) {
    var length = UInt64(bytes.count).littleEndian
    data.append(Data(bytes: &length, count: 8))
    data.append(contentsOf: bytes)
    data.append(contentsOf: [UInt8](repeating: 0, count: (8 - bytes.count % 8) % 8))
  }

  static func str(_ data: inout Data, _ text: String) { str(&data, Array(text.utf8)) }

  static func node(_ data: inout Data, _ path: String) throws {
    var info = stat()
    guard lstat(path, &info) == 0 else { throw FixtureTreeError("can't read \(path)") }
    str(&data, "(")
    str(&data, "type")
    switch info.st_mode & S_IFMT {
    case S_IFREG:
      str(&data, "regular")
      if info.st_mode & S_IXUSR != 0 {
        str(&data, "executable")
        str(&data, "")
      }
      str(&data, "contents")
      str(&data, Array(try Data(contentsOf: URL(fileURLWithPath: path))))
    case S_IFLNK:
      str(&data, "symlink")
      str(&data, "target")
      str(&data, Array(try FileManager.default.destinationOfSymbolicLink(atPath: path).utf8))
    default:
      str(&data, "directory")
      var names: [[UInt8]] = []
      let folder = opendir(path)!
      while let entry = readdir(folder) {
        var name = entry.pointee.d_name
        let bytes = withUnsafeBytes(of: &name) { Array($0.prefix(Int(entry.pointee.d_namlen))) }
        if bytes != [0x2E] && bytes != [0x2E, 0x2E] { names.append(bytes) }
      }
      closedir(folder)
      for name in names.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
        str(&data, "entry")
        str(&data, "(")
        str(&data, "name")
        str(&data, name)
        str(&data, "node")
        try node(&data, path + "/" + String(decoding: name, as: UTF8.self))
        str(&data, ")")
      }
    }
    str(&data, ")")
  }
}
