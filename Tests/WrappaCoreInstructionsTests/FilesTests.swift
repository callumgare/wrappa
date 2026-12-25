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

  func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: contents.appending(path: path).path)
  }

  func text(_ path: String) throws -> String {
    try String(contentsOf: contents.appending(path: path), encoding: .utf8)
  }

  func attributes(_ url: URL) throws -> [FileAttributeKey: Any] {
    try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
  }

  /// A folder `src/assets` holding `one` and `sub/two`.
  func assets() throws -> URL {
    _ = try source("assets/one", "1")
    _ = try source("assets/sub/two", "2")
    return root.appending(path: "src/assets")
  }

  @Test func aFileGoesAtItsDestinationOrIntoAFolderEndingInSlashOrThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let file = try source("a.txt", "a")
    try FileCopy.add(file, to: "Resources/b.txt", in: contents, mode: nil)
    try FileCopy.add(file, to: "Resources/into/", in: contents, mode: nil)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/there"), withIntermediateDirectories: true)
    try FileCopy.add(file, to: "Resources/there", in: contents, mode: nil)
    #expect(exists("Resources/b.txt"))
    #expect(exists("Resources/into/a.txt"))
    #expect(exists("Resources/there/a.txt"))
  }

  @Test func aFolderGoesAtItsDestinationWhenNothingIsThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: nil)
    // A trailing / on <dest> changes nothing for a folder, as for cp.
    try FileCopy.add(try assets(), to: "Resources/other/", in: contents, mode: nil)
    for path in ["Resources/game/one", "Resources/game/sub/two", "Resources/other/one"] {
      #expect(exists(path), "\(path)")
    }
    #expect(!exists("Resources/game/assets"))
  }

  @Test func aFolderGoesIntoAFolderThereUnderItsOwnName() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/game"), withIntermediateDirectories: true)
    try "kept".write(
      to: contents.appending(path: "Resources/game/kept"), atomically: true, encoding: .utf8)
    try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: nil)
    for path in [
      "Resources/game/assets/one", "Resources/game/assets/sub/two", "Resources/game/kept",
    ] {
      #expect(exists(path), "\(path)")
    }
  }

  @Test func aFolderWrittenEndingInSlashAddsItsContents() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
    try "kept".write(
      to: contents.appending(path: "Resources/kept"), atomically: true, encoding: .utf8)
    try "old".write(
      to: contents.appending(path: "Resources/one"), atomically: true, encoding: .utf8)
    try FileCopy.add(try assets(), to: "Resources", in: contents, mode: nil, form: .contents)
    for path in ["Resources/one", "Resources/sub/two", "Resources/kept"] {
      #expect(exists(path), "\(path)")
    }
    #expect(try text("Resources/one") == "1")
    #expect(!exists("Resources/assets"))
  }

  @Test func aFolderMergesIntoItsNamesakeFileByFile() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/assets/sub"), withIntermediateDirectories: true)
    try "kept".write(
      to: contents.appending(path: "Resources/assets/sub/kept"), atomically: true,
      encoding: .utf8)
    try FileCopy.add(try assets(), to: "Resources", in: contents, mode: nil)
    for path in ["Resources/assets/one", "Resources/assets/sub/two", "Resources/assets/sub/kept"] {
      #expect(exists(path), "\(path)")
    }
  }

  @Test func neitherAFileNorAFolderReplacesTheOther() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/game/one"), withIntermediateDirectories: true)
    #expect(throws: (any Error).self) {
      try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: nil, form: .contents)
    }
    try "file".write(to: contents.appending(path: "Resources/f"), atomically: true, encoding: .utf8)
    #expect(throws: (any Error).self) {
      try FileCopy.add(try assets(), to: "Resources/f", in: contents, mode: nil, form: .contents)
    }
  }

  @Test func modesAndTimesAreKeptOnFilesAndFolders() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try assets()
    let then = Date(timeIntervalSince1970: 1_577_836_800)
    let manager = FileManager.default
    try manager.setAttributes(
      [.posixPermissions: 0o640, .modificationDate: then],
      ofItemAtPath: folder.appending(path: "one").path(percentEncoded: false))
    try manager.setAttributes(
      [.posixPermissions: 0o750, .modificationDate: then],
      ofItemAtPath: folder.appending(path: "sub").path(percentEncoded: false))
    try FileCopy.add(folder, to: "Resources/game", in: contents, mode: nil)
    for path in ["Resources/game/one", "Resources/game/sub"] {
      let own = try attributes(contents.appending(path: path))
      #expect(own[.modificationDate] as? Date == then, "\(path)")
    }
    #expect(
      try attributes(contents.appending(path: "Resources/game/one"))[.posixPermissions] as? Int
        == 0o640)
    #expect(
      try attributes(contents.appending(path: "Resources/game/sub"))[.posixPermissions] as? Int
        == 0o750)
  }

  @Test func aFolderAddedAsContentsGivesItsModeAndTimeToTheFolderThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try assets()
    let then = Date(timeIntervalSince1970: 1_577_836_800)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o700, .modificationDate: then],
      ofItemAtPath: folder.path(percentEncoded: false))
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
    try FileCopy.add(folder, to: "Resources", in: contents, mode: nil, form: .contents)
    let own = try attributes(contents.appending(path: "Resources"))
    #expect(own[.posixPermissions] as? Int == 0o700)
    #expect(own[.modificationDate] as? Date == then)
  }

  @Test func aSourceLinkIsAddedAsALinkUnlessWrittenEndingInSlash() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try assets()
    let link = root.appending(path: "src/link")
    try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "assets")
    try FileCopy.add(link, to: "Resources/as-link", in: contents, mode: nil)
    try FileCopy.add(link, to: "Resources/followed", in: contents, mode: nil, form: .contents)
    #expect(
      try FileManager.default.destinationOfSymbolicLink(
        atPath: contents.appending(path: "Resources/as-link").path) == "assets")
    #expect(exists("Resources/followed/sub/two"))
    _ = folder
  }

  @Test func aLinkInsideAFolderIsCopiedAsALink() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try assets()
    try FileManager.default.createSymbolicLink(
      atPath: folder.appending(path: "to-one").path, withDestinationPath: "one")
    try FileCopy.add(folder, to: "Resources/game", in: contents, mode: nil)
    #expect(
      try FileManager.default.destinationOfSymbolicLink(
        atPath: contents.appending(path: "Resources/game/to-one").path) == "one")
  }

  @Test func aFileIsWrittenThroughALinkThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let manager = FileManager.default
    try manager.createDirectory(
      at: contents.appending(path: "Resources/real"), withIntermediateDirectories: true)
    try "old".write(
      to: contents.appending(path: "Resources/real/target"), atomically: true, encoding: .utf8)
    try manager.createSymbolicLink(
      atPath: contents.appending(path: "Resources/to-file").path,
      withDestinationPath: "real/target")
    try manager.createSymbolicLink(
      atPath: contents.appending(path: "Resources/to-folder").path, withDestinationPath: "real")
    try manager.createSymbolicLink(
      atPath: contents.appending(path: "Resources/to-nothing").path,
      withDestinationPath: "real/made")
    let file = try source("a.txt", "new")
    try FileCopy.add(file, to: "Resources/to-file", in: contents, mode: nil)
    try FileCopy.add(file, to: "Resources/to-folder", in: contents, mode: nil)
    try FileCopy.add(file, to: "Resources/to-nothing", in: contents, mode: nil)
    #expect(try text("Resources/real/target") == "new")
    #expect(
      try manager.destinationOfSymbolicLink(
        atPath: contents.appending(path: "Resources/to-file").path) == "real/target")
    #expect(exists("Resources/real/a.txt"))
    #expect(try text("Resources/real/made") == "new")
  }

  @Test func aLinkCopiedReplacesALinkThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let manager = FileManager.default
    try manager.createDirectory(
      at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
    try "kept".write(
      to: contents.appending(path: "Resources/target"), atomically: true, encoding: .utf8)
    try manager.createSymbolicLink(
      atPath: contents.appending(path: "Resources/link").path, withDestinationPath: "target")
    let link = root.appending(path: "src/link")
    try manager.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "elsewhere")
    try FileCopy.add(link, to: "Resources/link", in: contents, mode: nil)
    #expect(
      try manager.destinationOfSymbolicLink(
        atPath: contents.appending(path: "Resources/link").path) == "elsewhere")
    #expect(try text("Resources/target") == "kept")
  }

  @Test func anUnpackedArchiveKeepsTheFolderThereAsItIs() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try assets()
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
    let resources = contents.appending(path: "Resources")
    let before = try attributes(resources)[.posixPermissions] as? Int
    try FileCopy.add(folder, to: "Resources", in: contents, mode: nil, form: .unpacked)
    #expect(exists("Resources/sub/two"))
    #expect(try attributes(resources)[.posixPermissions] as? Int == before)
  }

  @Test func theTopFolderKeepsItsModeAndTimeToo() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try assets()
    let then = Date(timeIntervalSince1970: 1_577_836_800)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o750, .modificationDate: then],
      ofItemAtPath: folder.path(percentEncoded: false))
    try FileCopy.add(folder, to: "Resources/game", in: contents, mode: nil)
    let own = try attributes(contents.appending(path: "Resources/game"))
    #expect(own[.posixPermissions] as? Int == 0o750)
    #expect(own[.modificationDate] as? Date == then)
  }

  @Test func chmodSetsEveryFolderAddedAndTheFolderThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: 0o700)
    for path in ["Resources/game", "Resources/game/sub", "Resources/game/one"] {
      #expect(
        try attributes(contents.appending(path: path))[.posixPermissions] as? Int == 0o700,
        "\(path)")
    }
    try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: 0o750, form: .contents)
    #expect(
      try attributes(contents.appending(path: "Resources/game"))[.posixPermissions] as? Int
        == 0o750)
  }

  /// A disc's folders are read-only; a second disc merged in still lands.
  @Test func aFolderMergesIntoAReadOnlyFolderWhichKeepsItsMode() throws {
    defer {
      try? AppTree.removeTree(root)
    }
    let folder = try assets()
    for path in [folder.appending(path: "sub"), folder] {
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o555], ofItemAtPath: path.path(percentEncoded: false))
    }
    try FileCopy.add(folder, to: "C/discs", in: contents, mode: nil, form: .contents)
    let other = root.appending(path: "other")
    try FileManager.default.createDirectory(
      at: other.appending(path: "sub"), withIntermediateDirectories: true)
    try "3".write(to: other.appending(path: "sub/three"), atomically: true, encoding: .utf8)
    try "new".write(to: other.appending(path: "one"), atomically: true, encoding: .utf8)
    try FileCopy.add(other, to: "C/discs", in: contents, mode: nil, form: .contents)
    #expect(exists("C/discs/sub/three"))
    #expect(try text("C/discs/one") == "new")
    // The folder merged in gives its mode, as cp -p gives it.
    #expect(
      try attributes(contents.appending(path: "C/discs/sub"))[.posixPermissions] as? Int
        == attributes(other.appending(path: "sub"))[.posixPermissions] as? Int)
    try FileCopy.add(folder, to: "C/again", in: contents, mode: nil, form: .contents)
    try FileCopy.add(folder, to: "C/again", in: contents, mode: nil, form: .contents)
    #expect(
      try attributes(contents.appending(path: "C/again/sub"))[.posixPermissions] as? Int == 0o555)
  }

  @Test func aFolderIsMergedThroughALinkToAFolderThere() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/real"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: contents.appending(path: "Resources/game").path, withDestinationPath: "real")
    try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: nil)
    try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: nil, form: .contents)
    #expect(exists("Resources/real/assets/sub/two"))
    #expect(exists("Resources/real/sub/two"))
  }

  @Test func aFolderIsNotMadeWhereALinkLeadsToNothing() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: contents.appending(path: "Resources/game").path, withDestinationPath: "nowhere")
    #expect(throws: (any Error).self) {
      try FileCopy.add(try assets(), to: "Resources/game", in: contents, mode: nil)
    }
    #expect(!exists("Resources/nowhere"))
  }

  /// `..` from `Contents/` is the app's own folder, and nothing above it.
  @Test func dotDotIsTheAppsOwnFolder() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let above = try attributes(root)
    try FileCopy.add(try assets(), to: "..", in: contents, mode: 0o700, form: .contents)
    #expect(FileManager.default.fileExists(atPath: root.appending(path: "App.app/sub/two").path))
    #expect(try attributes(root)[.posixPermissions] as? Int == above[.posixPermissions] as? Int)
    let empty = root.appending(path: "empty")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    try FileCopy.add(empty, to: "..", in: contents, mode: 0o700, form: .unpacked)
    #expect(try attributes(root)[.posixPermissions] as? Int == above[.posixPermissions] as? Int)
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
