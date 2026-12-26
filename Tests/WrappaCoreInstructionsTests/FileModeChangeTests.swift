import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaCoreInstructions

/// docs/wrapp/instructions/add.md § "ADD" - `--chmod` takes `chmod`'s own syntax.
@Suite struct FileModeChangeTests {
  struct Case: Sendable, CustomTestStringConvertible {
    var text: String
    var mode: Int
    var folder = false
    var gives: Int
    var testDescription: String { "\(text) on \(String(mode, radix: 8))" }
  }

  @Test(arguments: [
    // Octal sets the whole mode, whatever it was.
    Case(text: "755", mode: 0o600, gives: 0o755),
    Case(text: "0644", mode: 0o777, gives: 0o644),
    Case(text: "000", mode: 0o755, gives: 0o000),
    // Symbolic clauses change the mode there.
    Case(text: "u+w", mode: 0o555, gives: 0o755),
    Case(text: "a-w", mode: 0o755, gives: 0o555),
    Case(text: "-w", mode: 0o777, gives: 0o555),
    Case(text: "go=", mode: 0o755, gives: 0o700),
    Case(text: "+x", mode: 0o644, gives: 0o755),
    Case(text: "ug+rw,o-rwx", mode: 0o444, gives: 0o660),
    Case(text: "u+w,g-r+w", mode: 0o544, gives: 0o724),
    Case(text: "g=u", mode: 0o750, gives: 0o770),
    Case(text: "o=g", mode: 0o751, gives: 0o755),
    // X: execute for a folder, and for a file some class may already execute.
    Case(text: "u=rwX,go=rX", mode: 0o600, gives: 0o644),
    Case(text: "u=rwX,go=rX", mode: 0o700, gives: 0o755),
    Case(text: "u=rwX,go=rX", mode: 0o500, folder: true, gives: 0o755),
    Case(text: "a+X", mode: 0o640, gives: 0o640),
    Case(text: "a+X", mode: 0o610, gives: 0o711),
  ])
  func changesAMode(_ test: Case) throws {
    let change = try FileModeChange(test.text)
    #expect(change.applied(to: test.mode, folder: test.folder) == test.gives)
  }

  @Test(arguments: ["", "1777", "800", "u", "u+s", "+t", "u+w,", "z+w", "u+rg", "755,u+w"])
  func refusesWhatChmodWouldNotTake(text: String) {
    #expect(throws: (any Error).self) { try FileModeChange(text) }
  }

  /// What `ADD` accepts when it's planned is what's parsed when it runs.
  @Test(arguments: ["755", "0644", "u+w", "go-w", "u=rwX,go=rX", "g=u", "a+X,u-x", "="])
  func thePlannedPatternTakesWhatIsParsed(text: String) throws {
    #expect(text.wholeMatch(of: try Regex(Add.modePattern)) != nil)
    _ = try FileModeChange(text)
  }

  @Test(arguments: ["1777", "u", "u+s", "u+w,", "z+w"])
  func thePlannedPatternRefusesWhatIsntParsed(text: String) throws {
    #expect(text.wholeMatch(of: try Regex(Add.modePattern)) == nil)
  }

  /// A symbolic mode changes each file's and folder's own mode: a read-only disc's folders
  /// given `u+w` become writable and keep the rest of their mode.
  @Test func aSymbolicModeChangesEachModeAdded() throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-modes-\(UUID().uuidString)", directoryHint: .isDirectory)
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    let disc = root.appending(path: "disc", directoryHint: .isDirectory)
    defer { try? AppTree.removeTree(root) }
    let manager = FileManager.default
    try manager.createDirectory(at: contents, withIntermediateDirectories: true)
    try manager.createDirectory(at: disc.appending(path: "data"), withIntermediateDirectories: true)
    try "x".write(to: disc.appending(path: "setup.exe"), atomically: true, encoding: .utf8)
    try "y".write(to: disc.appending(path: "data/a.dat"), atomically: true, encoding: .utf8)
    for (path, mode) in [("setup.exe", 0o555), ("data/a.dat", 0o444), ("data", 0o555), ("", 0o555)]
    {
      try manager.setAttributes(
        [.posixPermissions: mode], ofItemAtPath: disc.appending(path: path).path)
    }
    defer {
      for path in ["", "data"] {
        try? manager.setAttributes(
          [.posixPermissions: 0o755], ofItemAtPath: disc.appending(path: path).path)
      }
    }
    try FileCopy.add(disc, to: "C", in: contents, mode: try FileModeChange("u+w"), form: .contents)
    for (path, mode) in [
      ("C", 0o755), ("C/data", 0o755), ("C/setup.exe", 0o755), ("C/data/a.dat", 0o644),
    ] {
      let found = try manager.attributesOfItem(atPath: contents.appending(path: path).path)
      #expect(found[.posixPermissions] as? Int == mode, "\(path)")
    }
  }
}
