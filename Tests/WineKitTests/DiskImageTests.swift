import DiskImages
import Foundation
import Testing
import WrappaTestSupport

@testable import WineKit

/// Detaching the prefix's image against a fake `hdiutil` and `diskutil`: nothing is
/// attached.
///
/// @see docs/implementation-notes.md § "Attaching disk images"
@Suite struct DetachingTests {
  let root: TemporaryFolder
  let fake: FakeDiskTools
  let imaging: HDIUtilImaging
  let mount: URL
  let image: URL

  init() throws {
    root = try TemporaryFolder("winekit-detach")
    fake = try FakeDiskTools(in: root.url.appending(path: "tools", directoryHint: .isDirectory))
    imaging = HDIUtilImaging(
      tools: DiskImages.Tools(
        hdiutil: fake.hdiutil, diskutil: fake.diskutil, attachLock: fake.attachLock))
    mount = root.url.appending(path: "wine/com.example.drift/prefix", directoryHint: .isDirectory)
    image = root.url.appending(path: "Drift.app/Contents/SharedSupport/wine-prefix.dmg")
  }

  /// An image whose volume isn't at the mount point (unmounted, or a killed session's
  /// left elsewhere) is still found by the image's path, and detached.
  @Test func findsTheImageByItsPathToo() throws {
    try fake.attach(device: "/dev/disk7", image: image, mountPoint: nil)
    try fake.attach(
      device: "/dev/disk8", image: root.url.appending(path: "other.dmg"), mountPoint: nil)
    #expect(try imaging.detach(mount, image: image))
    #expect(fake.devices == ["/dev/disk8"])
  }

  @Test func findsTheImageByItsMountPoint() throws {
    try fake.attach(device: "/dev/disk7", image: image, mountPoint: mount)
    #expect(imaging.isAttached(at: mount))
    #expect(try imaging.detach(mount, image: nil))
    #expect(fake.devices.isEmpty)
    #expect(!imaging.isAttached(at: mount))
  }

  /// `hdiutil info` failing is "can't tell", never "detached".
  @Test func aFailedInfoIsAnError() throws {
    try fake.attach(device: "/dev/disk7", image: image, mountPoint: mount)
    fake.set("info-fails")
    #expect(throws: WineError.self) { try imaging.detach(mount, image: image) }
    #expect(!imaging.detach(mount))
    #expect(imaging.isAttached(at: mount))
    #expect(fake.devices == ["/dev/disk7"])
  }

  /// An escalation that only unmounts leaves the image attached.
  @Test func anUnmountAloneIsntADetach() throws {
    try fake.attach(device: "/dev/disk7", image: image, mountPoint: mount)
    fake.set("detach-refused")
    #expect(try !imaging.detach(mount, image: image))
    #expect(fake.calls.contains("diskutil unmountDisk force /dev/disk7"))
    #expect(fake.devices == ["/dev/disk7"])
  }
}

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
  @Test func packsAttachesThroughAShadowAndDetaches() async throws {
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
    _ = await waitForExit(busy, timeout: .seconds(60))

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
