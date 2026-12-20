import Darwin
import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// What a path scheme's handler wrote for a download, taken out of its reach and then
/// checked as its own (`HandlerOutput.take`): so a process it left running can't swap in
/// a link between the check and wrappa taking it.
/// @see docs/extensions/extension-protocol.md § "Resolving" - its download answers the
/// file or folder it wrote in temp, which must be its own there, or the download fails
@Suite struct HandlerOutputTests {
  let root: URL
  let temp: URL
  let aside: URL

  init() throws {
    root = testTemporaryDirectory.appending(
      path: "wrappa-handler-output-\(UUID().uuidString)", directoryHint: .isDirectory)
    temp = root.appending(path: "temp", directoryHint: .isDirectory)
    aside = root.appending(path: "aside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
  }

  func remove() { try? FileManager.default.removeItem(at: root) }

  @Test func aFileIsMovedOutOfTheHandlersFolderBeforeItsChecked() throws {
    defer { remove() }
    let written = temp.appending(path: "patch.txt")
    try Data("patch\n".utf8).write(to: written)
    let taken = try HandlerOutput.take(written, in: temp, aside: aside, by: "ftp:1", url: "ftp://x")
    #expect(taken.path(percentEncoded: false).hasPrefix(aside.path(percentEncoded: false)))
    #expect(!FileManager.default.fileExists(atPath: written.path(percentEncoded: false)))
    #expect(try String(contentsOf: taken, encoding: .utf8) == "patch\n")
    // What's left in the handler's folder afterwards never reaches what was taken.
    try Data("swapped\n".utf8).write(to: written)
    #expect(try String(contentsOf: taken, encoding: .utf8) == "patch\n")
  }

  @Test func aFolderIsTakenWhole() throws {
    defer { remove() }
    let written = temp.appending(path: "pack", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: written.appending(path: "inner"), withIntermediateDirectories: true)
    try Data("a\n".utf8).write(to: written.appending(path: "inner/a.txt"))
    try FileManager.default.createSymbolicLink(
      atPath: written.appending(path: "link").path(percentEncoded: false),
      withDestinationPath: "inner")
    let taken = try HandlerOutput.take(written, in: temp, aside: aside, by: "ftp:1", url: "ftp://x")
    #expect(try String(contentsOf: taken.appending(path: "inner/a.txt"), encoding: .utf8) == "a\n")
  }

  @Test func aHardLinkIsRefusedOnceTaken() throws {
    defer { remove() }
    let other = root.appending(path: "other.txt")
    try Data("secret\n".utf8).write(to: other)
    let written = temp.appending(path: "patch.txt")
    #expect(link(other.path(percentEncoded: false), written.path(percentEncoded: false)) == 0)
    #expect {
      try HandlerOutput.take(written, in: temp, aside: aside, by: "ftp:1", url: "ftp://x")
    } throws: {
      "\($0)".contains("hard link") && "\($0)".contains(written.path(percentEncoded: false))
    }
    // Nothing kept aside of what was refused.
    #expect(
      (try? FileManager.default.contentsOfDirectory(atPath: aside.path(percentEncoded: false)))?
        .isEmpty ?? true)
  }

  @Test func aLinkLeadingOutIsRefused() throws {
    defer { remove() }
    let other = root.appending(path: "other.txt")
    try Data("secret\n".utf8).write(to: other)
    let written = temp.appending(path: "patch.txt")
    try FileManager.default.createSymbolicLink(
      atPath: written.path(percentEncoded: false),
      withDestinationPath: other.path(percentEncoded: false))
    #expect {
      try HandlerOutput.take(written, in: temp, aside: aside, by: "ftp:1", url: "ftp://x")
    } throws: { "\($0)".contains("outside its temporary folder") }
    #expect(FileManager.default.fileExists(atPath: other.path(percentEncoded: false)))
  }

  @Test func aFileThroughALinkedFolderIsntTaken() throws {
    defer { remove() }
    let elsewhere = root.appending(path: "elsewhere", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    try Data("secret\n".utf8).write(to: elsewhere.appending(path: "secret.txt"))
    try FileManager.default.createSymbolicLink(
      atPath: temp.appending(path: "out").path(percentEncoded: false),
      withDestinationPath: elsewhere.path(percentEncoded: false))
    let written = temp.appending(path: "out/secret.txt")
    #expect {
      try HandlerOutput.take(written, in: temp, aside: aside, by: "ftp:1", url: "ftp://x")
    } throws: { "\($0)".contains("outside its temporary folder") }
    #expect(
      FileManager.default.fileExists(
        atPath: elsewhere.appending(path: "secret.txt").path(percentEncoded: false)))
  }
}
