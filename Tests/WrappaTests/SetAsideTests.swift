import Foundation
import Testing
import WrappaExecutor
import WrappaPlanner

@testable import Wrappa

/// What a mount type's place step may ask wrappa to set aside at build: a path in the
/// tree that its writes name, which names a file or folder.
/// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
@Suite struct BuildSetAsideTests {
  /// A tree holding `Resources/saves`, the path a type's writes name.
  private func tree() throws -> (root: URL, contents: URL, handling: PlannedHandling) {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-set-aside-\(UUID().uuidString)", directoryHint: .isDirectory)
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/saves"), withIntermediateDirectories: true)
    var handling = PlannedHandling(point: .mountType, by: "Wrappfile:1", handler: nil, steps: [])
    handling.typeName = "swap"
    handling.replacesTarget = true
    handling.writes = ["Resources/saves"]
    return (root, contents, handling)
  }

  @Test(arguments: ["Resources/saves/..", "Resources/saves/.", "Resources/saves/"])
  func aPathWhoseLastPartIsntANameIsRefused(_ asked: String) async throws {
    let (root, contents, handling) = try tree()
    defer { try? FileManager.default.removeItem(at: root) }
    let asides = SetAsides()
    let path = contents.path(percentEncoded: false) + asked
    await #expect(throws: (any Error).self) {
      try await Builder.setAside(path, of: handling, asides, in: contents)
    }
    // Nothing was moved: Resources and its saves are where they were.
    #expect(
      FileManager.default.fileExists(
        atPath: contents.appending(path: "Resources/saves").path(percentEncoded: false)))
    #expect(await asides.putBack().isEmpty)
  }

  @Test func aPathItsWritesNameIsSetAside() async throws {
    let (root, contents, handling) = try tree()
    defer { try? FileManager.default.removeItem(at: root) }
    let asides = SetAsides()
    let saves = contents.appending(path: "Resources/saves")
    try await Builder.setAside(
      saves.path(percentEncoded: false), of: handling, asides, in: contents)
    #expect(!FileManager.default.fileExists(atPath: saves.path(percentEncoded: false)))
    #expect(await asides.putBack().isEmpty)
    #expect(FileManager.default.fileExists(atPath: saves.path(percentEncoded: false)))
  }
}
