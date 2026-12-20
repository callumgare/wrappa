import Foundation
import Testing
import WrappaExecutor

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaLaunch

/// What a mount type's place step may ask wrappa to set aside at launch: a path outside
/// the app, in a folder its needs let it write, which names a file or folder.
/// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
@Suite struct LaunchSetAsideTests {
  @Test(arguments: ["config/..", "config/.", "config/"])
  func aPathWhoseLastPartIsntANameIsRefused(_ asked: String) async throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-launch-set-aside-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appending(path: "store/contents", directoryHint: .isDirectory)
    let app = root.appending(path: "App.app", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: store.appending(path: "config"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let asides = SetAsides()
    await #expect(throws: (any Error).self) {
      try await LaunchSession.setAside(
        store.path(percentEncoded: false) + asked, writable: [store], app: app, asides)
    }
    #expect(
      FileManager.default.fileExists(
        atPath: store.appending(path: "config").path(percentEncoded: false)))
    #expect(await asides.putBack().isEmpty)
  }

  /// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside" - never that folder itself (a store's `contents/`)
  @Test(arguments: ["", "/../contents"])
  func aFolderItsNeedsLetItWriteIsntItselfSetAside(_ suffix: String) async throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-launch-set-aside-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appending(path: "store/contents")
    let app = root.appending(path: "App.app", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: store.appending(path: "config"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let asides = SetAsides()
    await #expect(throws: (any Error).self) {
      try await LaunchSession.setAside(
        store.path(percentEncoded: false) + suffix, writable: [store], app: app, asides)
    }
    #expect(
      FileManager.default.fileExists(
        atPath: store.appending(path: "config").path(percentEncoded: false)))
    #expect(await asides.putBack().isEmpty)
  }
}
