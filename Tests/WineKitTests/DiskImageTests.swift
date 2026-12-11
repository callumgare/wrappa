import DiskImages
import Foundation
import Testing

@testable import WineKit

/// Whether to make and attach real disk images: opt-in, as a stuck attach wedges every
/// later attach on the Mac.
private let diskImagesWanted = ProcessInfo.processInfo.environment["WRAPPA_TEST_DISK_IMAGES"] == "1"

/// The prefix's real image, through `hdiutil`: a small folder packed, attached with a
/// shadow, written through, detached and attached again, and a busy detach. Every mount
/// point is in the test's own folder, and everything attached is detached.
///
/// @see docs/implementation-notes.md § "Attaching disk images"
@Suite(
  .serialized,
  .enabled(if: diskImagesWanted, "real disk images are tested with WRAPPA_TEST_DISK_IMAGES=1"))
struct DiskImageTests {
  let imaging = HDIUtilImaging()

  /// @see docs/modules/wine.md § "Packing"
  @Test func packsAttachesThroughAShadowAndDetaches() throws {
    let root = try TemporaryFolder("winekit-dmg")
    let sharedSupport = try root.folder("Contents/SharedSupport")
    let prefix = try root.folder("Contents/SharedSupport/wine-prefix")
    try write("game", to: prefix.appending(path: "drive_c/Games/Drift/Drift.exe"))
    try write(
      "WINE REGISTRY Version 2\n;; All keys relative to \\\\Machine\n\n",
      to: prefix.appending(path: "system.reg"))
    let image = PrefixImage(sharedSupport: sharedSupport, imaging: imaging)
    let record = try image.pack(
      version: WineVersion(id: "macfixes-11.23-build4", has: []), home: "/Users/nobody")
    #expect(!FileManager.default.fileExists(atPath: image.folder.path))
    #expect(record.image.sha256 == (try PrefixRecord.sha256(of: image.image)))

    let mount = root.url.appending(path: "mount", directoryHint: .isDirectory)
    let shadow = WineLaunchPlace.shadow(for: record, prefixData: root.url.appending(path: "data"))
    defer { imaging.detach(mount) }

    try imaging.attach(image.image, shadow: shadow, at: mount)
    #expect(imaging.isAttached(at: mount))
    let game = mount.appending(path: "drive_c/Games/Drift/Drift.exe")
    #expect((try? String(contentsOf: game, encoding: .utf8)) == "game")
    #expect(
      FileManager.default.fileExists(atPath: mount.appending(path: ".metadata_never_index").path))
    try write("saved", to: mount.appending(path: "drive_c/save.dat"))
    #expect(imaging.detach(mount))
    #expect(!imaging.isAttached(at: mount))
    #expect(FileManager.default.fileExists(atPath: shadow.path))

    try imaging.attach(image.image, shadow: shadow, at: mount)
    let saved = mount.appending(path: "drive_c/save.dat")
    #expect((try? String(contentsOf: saved, encoding: .utf8)) == "saved")

    // Busy: a process working in the volume. Detaching forces it.
    let busy = Process()
    busy.executableURL = URL(fileURLWithPath: "/bin/sleep")
    busy.arguments = ["30"]
    busy.currentDirectoryURL = mount.appending(path: "drive_c")
    try busy.run()
    defer { busy.terminate() }
    #expect(imaging.detach(mount))
    #expect(!imaging.isAttached(at: mount))
    busy.terminate()
    busy.waitUntilExit()

    // Unpacking copies it out read-only, with no shadow.
    try image.unpack(
      installed: WineVersion(id: "macfixes-11.23-build4", has: []),
      mountPoint: root.url.appending(path: "unpack", directoryHint: .isDirectory))
    #expect(
      FileManager.default.fileExists(
        atPath: image.folder.appending(path: "drive_c/Games/Drift/Drift.exe").path))
    #expect(
      !FileManager.default.fileExists(atPath: image.folder.appending(path: "drive_c/save.dat").path)
    )
    #expect(!imaging.isAttached(at: root.url.appending(path: "unpack")))
  }
}
