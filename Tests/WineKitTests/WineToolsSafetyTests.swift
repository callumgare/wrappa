import Darwin
import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// `FolderImaging`, recording each attach and detach, and failing an attach while
/// another of its own is attached.
final class RecordingImaging: DiskImaging, @unchecked Sendable {
  private let folder = FolderImaging()
  private let lock = NSLock()
  private var attachedNow: Set<String> = []
  private(set) var calls: [String] = []

  func makeImage(of source: URL, at image: URL) throws {
    try folder.makeImage(of: source, at: image)
  }

  func attach(_ image: URL, shadow: URL?, at mountPoint: URL) throws {
    try lock.withLock {
      calls.append("attach \(mountPoint.lastPathComponent)")
      guard attachedNow.isEmpty else {
        throw WineError("attached twice at once: \(attachedNow.sorted())")
      }
      attachedNow.insert(mountPoint.lastPathComponent)
    }
    try folder.attach(image, shadow: shadow, at: mountPoint)
  }

  func detach(_ mountPoint: URL, image: URL?) throws -> Bool {
    lock.withLock {
      calls.append("detach \(mountPoint.lastPathComponent) by \(image == nil ? "mount" : "image")")
      attachedNow.remove(mountPoint.lastPathComponent)
    }
    return try folder.detach(mountPoint, image: image)
  }

  func isAttached(at mountPoint: URL) -> Bool { folder.isAttached(at: mountPoint) }
}

/// @see docs/modules/wine/prefix.md § "Tools"
@Suite struct WineToolsSafetyTests {
  /// @see docs/modules/wine/prefix.md § "Tools" - plain `shadows` takes none, as it only reads
  @Test func listingShadowsMakesNothing() throws {
    let app = try ToolsApp()
    _ = try app.makeShadow { _ in }
    let prefix = try app.prefix
    #expect(WineShadows.list(prefix, images: []).count == 1)
    #expect(!FileManager.default.fileExists(atPath: prefix.place.folder.path))
  }

  /// @see docs/modules/wine/prefix.md § "Tools" - refuses the shadow of an image that's attached
  @Test func aShadowIsntRemovedWhileAnImageIsAttachedAtTheAppsMountPoint() throws {
    let app = try ToolsApp()
    let shadow = try app.makeShadow { _ in }
    let prefix = try app.prefix
    let image = app.app.appending(path: "Contents/SharedSupport/\(PrefixImage.imageName)")
    // A killed launch's attachment, with no session record saying so.
    try FolderImaging().attach(image, shadow: shadow, at: prefix.place.prefix)
    let error = #expect(throws: WineError.self) {
      try WineShadows.remove(app.record.image.sha256, from: prefix, imaging: FolderImaging())
    }
    #expect(error?.description.contains("attached") == true)
    #expect(FileManager.default.fileExists(atPath: shadow.path))
  }

  /// @see docs/modules/wine/prefix.md § "Tools" - one attachment at a time, each detached by its own mount point
  @Test func anAuditAttachesOneAtATimeAndDetachesByMountPoint() throws {
    let app = try ToolsApp()
    _ = try app.makeShadow { shadow in
      try write("saved\n", to: shadow.appending(path: "drive_c/game/save.txt"))
    }
    let imaging = RecordingImaging()
    let report = try WineAudit.run(try app.prefix, imaging: imaging, temp: app.root.folder("audit"))
    #expect(report.files == [WineAudit.File(path: "drive_c/game/save.txt", change: .added)])
    #expect(
      imaging.calls == [
        "attach image", "detach image by mount", "attach shadowed", "detach shadowed by mount",
      ])
  }

  /// @see docs/modules/wine/prefix.md § "Tools" - fails at once when the image is attached by a launch
  @Test func anAuditFailsAtOnceWhileTheAppsImageIsAttached() throws {
    let app = try ToolsApp()
    let shadow = try app.makeShadow { _ in }
    let prefix = try app.prefix
    let image = app.app.appending(path: "Contents/SharedSupport/\(PrefixImage.imageName)")
    try FolderImaging().attach(image, shadow: shadow, at: prefix.place.prefix)
    let imaging = RecordingImaging()
    let error = #expect(throws: WineError.self) {
      try WineAudit.run(prefix, imaging: imaging, temp: app.root.folder("audit"))
    }
    #expect(error?.description.contains("attached") == true)
    #expect(imaging.calls.isEmpty)
  }
}

/// @see docs/modules/wine/running-programs.md § "Running programs" - `--clear=<path>[;<path>…]`
@Suite struct ClearTests {
  @Test func aPathInTheImageIsRemovedAndOneMissingPassedOver() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    try write("stale", to: prefix.appending(path: "drive_c/game/wmLaunch.tmp"))
    #expect(try WineCommand.clear(#"C:\game\wmLaunch.tmp"#, in: prefix))
    #expect(
      !FileManager.default.fileExists(
        atPath: prefix.appending(path: "drive_c/game/wmLaunch.tmp").path))
    #expect(try !WineCommand.clear(#"C:\game\missing.tmp"#, in: prefix))
  }

  @Test func aPathThroughALinkIsRefusedAndWhatsBeyondKept() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    let outside = try root.folder("outside")
    try write("the person's", to: outside.appending(path: "save.dat"))
    try FileManager.default.createDirectory(
      at: prefix.appending(path: "drive_c"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: prefix.appending(path: "drive_c/saves").path, withDestinationPath: outside.path)
    let error = #expect(throws: WineError.self) {
      try WineCommand.clear(#"C:\saves\save.dat"#, in: prefix)
    }
    #expect(error?.description.contains("link") == true)
    #expect(text(at: outside.appending(path: "save.dat")) == "the person's")
    #expect(throws: WineError.self) { try WineCommand.clear(#"C:\saves"#, in: prefix) }
    #expect(linkTarget(at: prefix.appending(path: "drive_c/saves")) == outside.path)
  }
}
