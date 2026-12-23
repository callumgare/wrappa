import Darwin
import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// An app as the module's tools find one, made with `FolderImaging`: its bundle id, a
/// packed prefix and its record, and a home folder with its `prefix-data` store.
struct ToolsApp {
  static let id = "com.example.tools"
  let root: TemporaryFolder
  let app: URL
  let home: URL
  let record: PrefixRecord

  init() throws {
    root = try TemporaryFolder()
    app = root.url.appending(path: "Drift.app", directoryHint: .isDirectory)
    home = try root.folder("home")
    let plist: [String: Any] = ["CFBundleIdentifier": Self.id]
    try write(
      String(
        decoding: try PropertyListSerialization.data(
          fromPropertyList: plist, format: .xml, options: 0), as: UTF8.self),
      to: app.appending(path: "Contents/Info.plist"))
    let prefix = try root.folder("prefix")
    try write("base\n", to: prefix.appending(path: "drive_c/game/base.txt"))
    try write("kept\n", to: prefix.appending(path: "drive_c/game/kept.txt"))
    try write(
      """
      WINE REGISTRY Version 2
      ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

      [Software\\\\Drift] 1700000000
      "Volume"=dword:00000001

      """, to: prefix.appending(path: "user.reg"))
    let sharedSupport = app.appending(path: "Contents/SharedSupport", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: sharedSupport, withIntermediateDirectories: true)
    let image = sharedSupport.appending(path: PrefixImage.imageName)
    try FolderImaging().makeImage(of: prefix, at: image)
    record = try PrefixRecord(version: WineVersion(id: "fake-1.0-build1", has: []), image: image)
    try record.data.write(to: sharedSupport.appending(path: PrefixRecord.fileName))
  }

  /// The `prefix-data` store's folder, which the caller gives `WineKit`.
  var prefixData: URL {
    home.appending(
      path: "Library/Application Support/\(Self.id)/stores/prefix-data/contents",
      directoryHint: .isDirectory)
  }

  var prefix: WineAppPrefix {
    get throws {
      try WineAppPrefix(
        app: app, prefixData: prefixData,
        caches: home.appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory))
    }
  }

  /// The image's shadow in the store, a copy of the image's folder (as `FolderImaging`
  /// keeps one), changed by `change`.
  func makeShadow(_ change: (URL) throws -> Void) throws -> URL {
    let prefix = try self.prefix
    let shadow = try #require(prefix.shadow)
    try FileManager.default.createDirectory(
      at: shadow.deletingLastPathComponent(), withIntermediateDirectories: true)
    let image = app.appending(path: "Contents/SharedSupport/\(PrefixImage.imageName)")
    try FileManager.default.copyItem(at: FolderImaging.folder(of: image), to: shadow)
    try change(shadow)
    return shadow
  }
}

/// @see docs/modules/wine/prefix.md § "Tools"
@Suite struct WineToolsTests {
  @Test func anAppWithNoStoreHasNoShadows() throws {
    let app = try ToolsApp()
    #expect(WineShadows.list(try app.prefix, images: []).isEmpty)
  }

  @Test func shadowsAreListedByHashWithTheirImageInTheApp() throws {
    let app = try ToolsApp()
    let shadow = try app.makeShadow { _ in }
    let stale = try app.prefix.shadows.appending(path: "0000.shadow")
    try write("old", to: stale)
    let listed = WineShadows.list(try app.prefix, images: [app.record.image.sha256])
    #expect(listed.map(\.hash) == ["0000", app.record.image.sha256].sorted())
    let current = try #require(listed.first { $0.hash == app.record.image.sha256 })
    #expect(current.inApp)
    #expect(!current.attached)
    #expect(current.path == shadow.path(percentEncoded: false))
    #expect(current.size > 0)
    #expect(listed.first { $0.hash == "0000" }?.inApp == false)
  }

  @Test func removingAShadowTakesItOutOfTheList() throws {
    let app = try ToolsApp()
    _ = try app.makeShadow { _ in }
    try WineShadows.remove(app.record.image.sha256, from: try app.prefix, imaging: FolderImaging())
    #expect(WineShadows.list(try app.prefix, images: []).isEmpty)
    let missing = #expect(throws: WineError.self) {
      try WineShadows.remove("feed", from: try app.prefix, imaging: FolderImaging())
    }
    #expect(missing?.description.contains("feed") == true)
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - finding a shadow
  @Test func theShadowIsFoundByTheImagesHashInTheStoreGiven() throws {
    let app = try ToolsApp()
    let prefix = try app.prefix
    #expect(
      prefix.shadow
        == app.prefixData.appending(path: "shadow/\(app.record.image.sha256).shadow"))
  }

  @Test func theAttachedShadowIsntRemoved() throws {
    let app = try ToolsApp()
    let shadow = try app.makeShadow { _ in }
    let prefix = try app.prefix
    let session = WineSession(folder: prefix.place.folder.appending(path: "session"))
    let image = app.app.appending(path: "Contents/SharedSupport/\(PrefixImage.imageName)")
    try session.attach(image, shadow: shadow, at: prefix.place.prefix, imaging: FolderImaging())
    #expect(WineShadows.list(prefix, images: []).first?.attached == true)
    #expect(throws: WineError.self) {
      try WineShadows.remove(app.record.image.sha256, from: prefix, imaging: FolderImaging())
    }
  }

  @Test func anAuditListsWhatTheShadowChangesAndLeavesItAsItWas() throws {
    let app = try ToolsApp()
    let shadow = try app.makeShadow { shadow in
      try write("saved\n", to: shadow.appending(path: "drive_c/game/save.txt"))
      try write("changed\n", to: shadow.appending(path: "drive_c/game/base.txt"))
      try write("", to: shadow.appending(path: ".fseventsd/x"))
      // docs/modules/wine/prefix.md § "Tools" - the migration's marker is left out
      try write("1\n", to: shadow.appending(path: PrefixMigration.markerName))
      try write(
        """
        WINE REGISTRY Version 2
        ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

        [Software\\\\Drift] 1700000000
        "Volume"=dword:00000002
        "Name"="Ada"

        [Software\\\\Other] 1700000000
        "On"=dword:00000001

        """, to: shadow.appending(path: "user.reg"))
    }
    let before = try FileManager.default.contentsOfDirectory(
      atPath: shadow.path(percentEncoded: false))
    let temp = try app.root.folder("audit")
    let report = try WineAudit.run(try app.prefix, imaging: FolderImaging(), temp: temp)
    #expect(
      report.files == [
        WineAudit.File(path: "drive_c/game/base.txt", change: .changed),
        WineAudit.File(path: "drive_c/game/save.txt", change: .added),
      ])
    #expect(
      report.registry.map { "\($0.key) \($0.value ?? "-") \($0.change.rawValue)" } == [
        #"HKCU\Software\Drift Name added"#, #"HKCU\Software\Drift Volume changed"#,
        #"HKCU\Software\Other - added"#,
      ])
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: shadow.path(percentEncoded: false))
        == before)
    #expect(!FolderImaging().isAttached(at: temp.appending(path: "image")))
    #expect(!FolderImaging().isAttached(at: temp.appending(path: "shadowed")))
  }

  @Test func anAuditOfAnAppNeverOpenedFails() throws {
    let app = try ToolsApp()
    let error = #expect(throws: WineError.self) {
      try WineAudit.run(try app.prefix, imaging: FolderImaging(), temp: app.root.url)
    }
    #expect(error?.description.contains("hasn't been opened") == true)
  }
}

/// @see docs/modules/wine/drives-and-links.md § "Drives"
@Suite struct LaunchDriveTests {
  /// A launch's drive at a letter the image has a drive at replaces it for the launch.
  @Test func aLaunchsDriveOverTheImagesPutsItBackWhenRemoved() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    _ = try root.folder("prefix/drive_c/discs/disc-1")
    try WineDrive(letter: "d", link: "../drive_c/discs/disc-1", cdrom: true).place(in: prefix)
    let launch = try WineDrive(letter: "d", link: "/Volumes/Saves").replacing(in: prefix)
    #expect(launch.replaced == "../drive_c/discs/disc-1")
    #expect(launch.replacedCDROM == true)
    try launch.place(in: prefix)
    #expect(linkTarget(at: prefix.appending(path: "dosdevices/d:")) == "/Volumes/Saves")
    try launch.remove(from: prefix)
    #expect(linkTarget(at: prefix.appending(path: "dosdevices/d:")) == "../drive_c/discs/disc-1")
    #expect(try PrefixRegistry(prefix: prefix).value(WineDrive.drivesKey, "d:") == .string("cdrom"))
  }

  @Test func aBlockedLetterIsntReplacedSoItsBlockedAgain() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    let link = prefix.appending(path: "dosdevices/a:")
    try FileManager.default.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try WineDrive.block(link)
    let launch = try WineDrive(letter: "a", link: "/Volumes/Saves").replacing(in: prefix)
    #expect(launch.replaced == nil)
    try launch.place(in: prefix)
    try launch.remove(from: prefix)
    #expect(linkTarget(at: link) == PrefixSetup.blocked)
  }
}

/// @see docs/modules/wine/registry.md § "Registry layers" - `MachineGuid` is the module's own layer
@Suite struct IdentityLayerTests {
  @Test func identityRegOwnsANewLowerCaseMachineGuid() throws {
    let guid = UUID()
    let text = WineLaunchSession.identityText(guid)
    #expect(text.hasPrefix("REGEDIT4\n"))
    #expect(text.contains(#"[HKEY_LOCAL_MACHINE\Software\Microsoft\Cryptography]"#))
    #expect(text.contains("\"MachineGuid\"=\"\(guid.uuidString.lowercased())\""))
    #expect(WineLaunchSession.identityText() != WineLaunchSession.identityText())
  }
}
