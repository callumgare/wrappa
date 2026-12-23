import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaCoreInstructions

/// @see docs/wrapp/paths.md § "Paths without a scheme"
@Suite struct AppPathTests {
  @Test(arguments: [
    ("MacOS/tool", "MacOS/tool"), ("./Resources//game/", "Resources/game/"),
    ("Resources/../MacOS/x", "MacOS/x"), ("../extra", "../extra"), (".", ""),
  ])
  func normalizes(path: String, expected: String) throws {
    #expect(try AppPath.normalize(path) == expected)
  }

  @Test(arguments: ["../../foo", "/etc/hosts", "../.."])
  func refusesAPathOutsideTheApp(path: String) {
    #expect(throws: (any Error).self) { try AppPath.normalize(path) }
  }
}

/// @see docs/wrapp/instructions/add.md § "ADD"
@Suite struct FileCopyTests {
  let root: URL
  let contents: URL

  init() throws {
    root =
      testTemporaryDirectory
      .appending(path: "wrappa-copy-\(UUID().uuidString)", directoryHint: .isDirectory)
    contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
  }

  func source(_ name: String, _ text: String) throws -> URL {
    let url = root.appending(path: "src/\(name)")
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test func aFileGoesAtItsDestinationOrIntoAFolderEndingInSlash() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let file = try source("a.txt", "a")
    try FileCopy.add(file, to: "Resources/b.txt", in: contents, mode: nil)
    try FileCopy.add(file, to: "Resources/into/", in: contents, mode: nil)
    #expect(
      FileManager.default.fileExists(atPath: contents.appending(path: "Resources/b.txt").path))
    #expect(
      FileManager.default.fileExists(atPath: contents.appending(path: "Resources/into/a.txt").path))
  }

  @Test func aFoldersContentsAreMergedFileByFile() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try source("dir/one", "1")
    _ = try source("dir/sub/two", "2")
    try "old".write(to: contents.appending(path: "keep"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
    try "kept".write(
      to: contents.appending(path: "Resources/kept"), atomically: true, encoding: .utf8)
    try FileCopy.add(root.appending(path: "src/dir"), to: "Resources", in: contents, mode: nil)
    for path in ["Resources/one", "Resources/sub/two", "Resources/kept"] {
      #expect(
        FileManager.default.fileExists(atPath: contents.appending(path: path).path), "\(path)")
    }
  }

  @Test func itReplacesWhatsThereAndSetsTheModeGiven() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try "old".write(to: contents.appending(path: "x"), atomically: true, encoding: .utf8)
    try FileCopy.add(try source("x", "new"), to: "x", in: contents, mode: 0o755)
    #expect(try String(contentsOf: contents.appending(path: "x"), encoding: .utf8) == "new")
    let mode =
      try FileManager.default.attributesOfItem(atPath: contents.appending(path: "x").path)[
        .posixPermissions] as? Int
    #expect(mode == 0o755)
  }

  @Test func aChecksumIsTheSHA256OfTheBytes() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let file = try source("abc", "abc")
    #expect(
      try FileChecksum.of(file)
        == "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(throws: (any Error).self) {
      try FileChecksum.verify(file, matches: "sha256:00")
    }
  }

  @Test(arguments: ["755", "0644", "000"])
  func readsAMode(text: String) throws {
    #expect(try Add.mode(text) == Int(text, radix: 8))
  }
}

/// @see docs/isolation.md § "Paths outside the app"
@Suite struct AppTreeFileTests {
  @Test func aFileWhoseLinkLeadsOutOfTheAppIsRefused() throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-tree-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let outside = root.appending(path: "outside.ini")
    try "x=1".write(to: outside, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(
      at: contents.appending(path: "out.ini"), withDestinationURL: outside)
    try "x=1".write(to: contents.appending(path: "in.ini"), atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(
      at: contents.appending(path: "link.ini"),
      withDestinationURL: contents.appending(path: "in.ini"))
    let tree = AppTree(contents: contents)
    #expect(throws: (any Error).self) { try tree.file(contents.appending(path: "out.ini")) }
    #expect(try tree.file(contents.appending(path: "link.ini")).lastPathComponent == "in.ini")
  }
}
