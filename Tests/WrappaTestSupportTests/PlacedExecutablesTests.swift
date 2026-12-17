import Foundation
import Testing

@testable import WrappaTestSupport

/// A placed executable's link outlives its folder's removal until the test process ends,
/// so syspolicyd never finds a running process named by a deleted link.
/// @see docs/implementation-notes.md § "Hard-linked executables in tests"
@Suite struct PlacedExecutablesTests {
  func folder(_ name: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-placed-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  @Test func removingAFolderKeepsItsPlacedLinksAndTheirFoldersOnly() throws {
    let source = try folder("source")
    defer { FixtureTree.removeAll(source) }
    let program = source.appending(path: "program")
    try Data("#!/bin/sh\n".utf8).write(to: program)
    let root = try folder("case")
    defer { FixtureTree.removeAll(root) }
    let placed = root.appending(path: "bin/sub/program")
    try FileManager.default.createDirectory(
      at: placed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try placeExecutable(program, at: placed)
    let beside = root.appending(path: "bin/sub/program.rules.json")
    let other = root.appending(path: "other/file")
    try FileManager.default.createDirectory(
      at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
    for file in [beside, other, root.appending(path: "top")] {
      try Data("x".utf8).write(to: file)
    }
    // A copy is its own file: removed.
    let copy = root.appending(path: "bin/copy")
    try FileManager.default.copyItem(at: program, to: copy)

    FixtureTree.remove(root)

    #expect(fileExists(placed))
    for gone in [
      beside, other, other.deletingLastPathComponent(), root.appending(path: "top"), copy,
    ] {
      #expect(!fileExists(gone), "\(gone.path(percentEncoded: false)) was kept")
    }
    let record = try String(contentsOf: PlacedExecutables.record, encoding: .utf8)
    #expect(record.contains(root.path(percentEncoded: false) + "\n"))
  }

  @Test func aFolderWithNoPlacedLinkIsRemovedWhole() throws {
    let root = try folder("plain")
    try Data("x".utf8).write(to: root.appending(path: "file"))
    FixtureTree.remove(root)
    #expect(!fileExists(root))
  }

  @Test func whatAnEndedProcessKeptIsRemovedAndARunningOnesIsNot() throws {
    let records = try folder("records")
    defer { FixtureTree.removeAll(records) }
    let ended = try folder("ended")
    let running = try folder("running")
    defer { FixtureTree.removeAll(running) }
    let me = getpid()
    let started = try #require(PlacedExecutables.startTime(of: me))
    // The same pid with another start time is a process that has ended.
    try Data((ended.path(percentEncoded: false) + "\n").utf8)
      .write(to: records.appending(path: "\(me)-\(started - 1)"))
    try Data((running.path(percentEncoded: false) + "\n").utf8)
      .write(to: records.appending(path: "\(me)-\(started)"))

    PlacedExecutables.removeLeft(in: records)

    #expect(!fileExists(ended))
    #expect(!fileExists(records.appending(path: "\(me)-\(started - 1)")))
    #expect(fileExists(running))
    #expect(fileExists(records.appending(path: "\(me)-\(started)")))
  }
}
