import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaCoreInstructions

/// @see docs/wrapp/instructions/add.md § "ADD"
@Suite struct AddFormTests {
  struct Case: Sendable, CustomTestStringConvertible {
    var levels: [String?] = []
    var download = false
    var source: String
    var form: FileCopy.Form
    var testDescription: String { "\(source) \(levels)" }
  }

  @Test(arguments: [
    Case(source: "game/", form: .contents), Case(source: "game/.", form: .contents),
    Case(source: "game", form: .item),
    Case(download: true, source: "https://example.com/dl/", form: .item),
    Case(levels: [nil], download: true, source: "https://example.com/a.zip", form: .unpacked),
    Case(levels: ["ScummVM.app"], download: true, source: "https://example.com/a.dmg", form: .item),
    Case(
      levels: ["bass-cd-1.2/"], download: true, source: "https://example.com/a.zip",
      form: .contents),
  ])
  func howASourceIsAdded(_ given: Case) {
    #expect(
      Add.form(source: given.source, levels: given.levels, download: given.download) == given.form)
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

  @Test func aFileIsNeverWrittenThroughALinkLeadingOutOfTheApp() throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-tree-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let outside = root.appending(path: "outside.txt")
    try "x".write(to: outside, atomically: true, encoding: .utf8)
    for (name, destination) in [
      ("to-file", outside.path), ("to-nothing", root.appending(path: "none").path),
    ] {
      try FileManager.default.createSymbolicLink(
        atPath: contents.appending(path: name).path, withDestinationPath: destination)
    }
    let source = root.appending(path: "a.txt")
    try "a".write(to: source, atomically: true, encoding: .utf8)
    for name in ["to-file", "to-nothing"] {
      #expect(throws: (any Error).self) {
        try FileCopy.add(source, to: name, in: contents, mode: nil)
      }
    }
    #expect(try String(contentsOf: outside, encoding: .utf8) == "x")
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "none").path))
  }

  @Test func aFolderIsNeverMergedThroughALinkLeadingOutOfTheApp() throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-tree-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    let outside = root.appending(path: "outside")
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "game"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: contents.appending(path: "game/sub").path, withDestinationPath: outside.path)
    try FileManager.default.createSymbolicLink(
      atPath: contents.appending(path: "out").path, withDestinationPath: outside.path)
    let source = root.appending(path: "src")
    try FileManager.default.createDirectory(
      at: source.appending(path: "sub"), withIntermediateDirectories: true)
    try "a".write(to: source.appending(path: "sub/a"), atomically: true, encoding: .utf8)
    #expect(throws: (any Error).self) {
      try FileCopy.add(source, to: "game", in: contents, mode: nil, form: .contents)
    }
    #expect(throws: (any Error).self) {
      try FileCopy.add(source, to: "out", in: contents, mode: nil)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
  }
}
