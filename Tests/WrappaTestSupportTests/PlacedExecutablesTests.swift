import Foundation
import Testing

@testable import WrappaTestSupport

/// A placed executable's link outlives its folder's removal until the test process ends,
/// so syspolicyd never finds a running process named by a deleted link.
/// @see docs/testing.md § "Hard-linked executables"
@Suite struct PlacedExecutablesTests {
  func folder(_ name: String) throws -> URL {
    let folder =
      testTemporaryDirectory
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

  @Test func placedLinksShareThisProcesssCopyNotTheSourcesFile() throws {
    let source = try folder("source-copy")
    defer { FixtureTree.removeAll(source) }
    let program = source.appending(path: "program")
    try Data("#!/bin/sh\n".utf8).write(to: program)
    let root = try folder("copies")
    defer { FixtureTree.removeAll(root) }
    let first = root.appending(path: "a/handler")
    let second = root.appending(path: "b/handler")
    let renamed = root.appending(path: "b/other")
    for target in [first, second, renamed] {
      try FileManager.default.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try placeExecutable(program, at: target)
    }

    func inode(_ file: URL) -> ino_t {
      var info = stat()
      lstat(file.path(percentEncoded: false), &info)
      return info.st_ino
    }
    #expect(inode(first) == inode(second))
    #expect(inode(first) != inode(program))
    let copy = try PlacedExecutables.copy(of: program, named: "handler")
    #expect(inode(copy) == inode(first))
    // Every link to one file has one name, the copy too, so macOS never names a process by
    // one link's folder and another's name.
    #expect(copy.lastPathComponent == "handler")
    #expect(inode(renamed) != inode(first))
    #expect(
      copy.path(percentEncoded: false).hasPrefix(PlacedExecutables.own.path(percentEncoded: false)))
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
    let endedOwn = records.appending(path: "\(me)-\(started - 1)", directoryHint: .isDirectory)
    let runningOwn = records.appending(path: "\(me)-\(started)", directoryHint: .isDirectory)
    for (own, kept) in [(endedOwn, ended), (runningOwn, running)] {
      try FileManager.default.createDirectory(
        at: own.appending(path: "copies/0"), withIntermediateDirectories: true)
      try Data((kept.path(percentEncoded: false) + "\n").utf8).write(
        to: own.appending(path: "kept"))
    }
    PlacedExecutables.removeLeft(in: records)

    #expect(!fileExists(ended))
    #expect(!fileExists(endedOwn))
    #expect(fileExists(running))
    #expect(fileExists(runningOwn.appending(path: "copies/0")))
  }
}
