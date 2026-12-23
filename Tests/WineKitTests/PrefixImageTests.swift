import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// A prefix folder as a build leaves one: a registry holding the builder's paths and
/// host name, and scratch files.
private func makePrefix(in sharedSupport: URL, home: String) throws -> URL {
  let prefix = sharedSupport.appending(path: PrefixImage.folderName, directoryHint: .isDirectory)
  try write(
    """
    WINE REGISTRY Version 2
    ;; All keys relative to \\\\Machine

    [System\\\\CurrentControlSet\\\\Control\\\\ComputerName\\\\ComputerName] 1700000000
    "ComputerName"="BUILDERS-MAC"

    [Software\\\\Drift] 1700000000
    "Installed"="C:\\\\Games\\\\Drift"

    """, to: prefix.appending(path: "system.reg"))
  try write(
    """
    WINE REGISTRY Version 2
    ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

    [Software\\\\Drift] 1700000000
    "LastFolder"="Z:\\\\Users\\\\\(home.split(separator: "/").last!)\\\\Desktop"
    "Volume"=dword:00000050

    """, to: prefix.appending(path: "user.reg"))
  try write("game", to: prefix.appending(path: "drive_c/Games/Drift/Drift.exe"))
  for scratch in PrefixImage.scratchFolders {
    try write("scratch", to: prefix.appending(path: "\(scratch)/left.tmp"))
  }
  return prefix
}

/// @see docs/modules/wine/prefix.md § "Packing"
@Suite struct PrefixImageTests {
  let version = WineVersion(id: "macfixes-11.23-build4", has: [.msync, .pluginHook])

  @Test func packingCleansTheFolderMakesTheImageAndWritesTheRecord() throws {
    let root = try TemporaryFolder()
    let sharedSupport = try root.folder("Contents/SharedSupport")
    let home = "/Users/builder"
    _ = try makePrefix(in: sharedSupport, home: home)
    let image = PrefixImage(sharedSupport: sharedSupport, imaging: FolderImaging())
    let drive = PrefixRecord.Drive(letter: "d", path: "/Volumes/Drift", cdrom: true)
    let record = try image.pack(version: version, home: home, drives: [drive])

    #expect(!FileManager.default.fileExists(atPath: image.folder.path))
    #expect(try PrefixRecord.read(from: image.record) == record)
    #expect(record.image.sha256 == (try PrefixRecord.sha256(of: image.image)))
    #expect(record.wine.has == ["msync", "plugin-hook"])
    #expect(record.drives == [drive])

    let packed = FolderImaging.folder(of: image.image)
    let registry = try PrefixRegistry(prefix: packed)
    #expect(
      registry.key(#"HKLM\System\CurrentControlSet\Control\ComputerName\ComputerName"#) == nil)
    #expect(registry.value(#"HKCU\Software\Drift"#, "LastFolder") == nil)
    #expect(registry.value(#"HKCU\Software\Drift"#, "Volume") == .dword(0x50))
    #expect(registry.value(#"HKLM\Software\Drift"#, "Installed") == .string(#"C:\Games\Drift"#))
    for scratch in PrefixImage.scratchFolders {
      let folder = packed.appending(path: scratch)
      #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
    #expect(
      FileManager.default.fileExists(atPath: packed.appending(path: ".metadata_never_index").path))
    #expect(
      FileManager.default.fileExists(atPath: packed.appending(path: ".fseventsd/no_log").path))
    #expect(
      FileManager.default.fileExists(
        atPath: packed.appending(path: "drive_c/Games/Drift/Drift.exe").path))
  }

  @Test func packingAgainMakesANewImageAndSoANewShadow() throws {
    let root = try TemporaryFolder()
    let sharedSupport = try root.folder("Contents/SharedSupport")
    _ = try makePrefix(in: sharedSupport, home: "/Users/builder")
    let image = PrefixImage(sharedSupport: sharedSupport, imaging: FolderImaging())
    let first = try image.pack(version: version, home: "/Users/builder")
    try image.unpack(installed: version, mountPoint: try root.folder("mount"))
    let second = try image.pack(version: version, home: "/Users/builder")
    #expect(first.shadowName != second.shadowName)
    #expect(second.shadowName == "\(second.image.sha256).shadow")
  }

  /// Every Wine 11 prefix has a key named with emoji outside the Basic Multilingual
  /// Plane, which Wine writes as surrogate pairs; a lone surrogate is kept as written.
  @Test func packingKeepsSurrogatePairsAndLoneSurrogates() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("Contents/SharedSupport/wine-prefix")
    let user = """
      WINE REGISTRY Version 2
      ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

      [Control Panel\\\\International\\\\\\xd83c\\xdf0e\\xd83c\\xdf0f\\xd83c\\xdf0d] 1700000000
      "\\xd83c\\xdf0e"="\\xd83c\\xdf0f"
      "Lone"="a\\xd800b\\xdc00"

      """
    try write(user, to: prefix.appending(path: "user.reg"))
    try PrefixImage.clean(prefix, home: "/Users/builder")
    let registry = try PrefixRegistry(prefix: prefix)
    let key = #"HKCU\Control Panel\International\🌎🌏🌍"#
    #expect(registry.key(key) != nil)
    #expect(registry.value(key, "🌎") == .string("🌏"))
    let after = try String(contentsOf: prefix.appending(path: "user.reg"), encoding: .utf8)
    #expect(
      after.contains(
        #"[Control Panel\\International\\\xd83c\xdf0e\xd83c\xdf0f\xd83c\xdf0d]"#))
    #expect(after.contains(#""\xd83c\xdf0e"="\xd83c\xdf0f""#))
    #expect(after.contains(#""Lone"="a\xd800b\xdc00""#))
  }

  @Test func packingNeedsAPrefix() throws {
    let root = try TemporaryFolder()
    let image = PrefixImage(sharedSupport: root.url, imaging: FolderImaging())
    #expect(throws: WineError.self) { try image.pack(version: version, home: "/Users/x") }
  }

  /// @see docs/modules/wine/prefix.md § "The prefix"
  @Test func unpackingTurnsTheImageBackIntoAFolder() throws {
    let root = try TemporaryFolder()
    let sharedSupport = try root.folder("Contents/SharedSupport")
    _ = try makePrefix(in: sharedSupport, home: "/Users/builder")
    let image = PrefixImage(sharedSupport: sharedSupport, imaging: FolderImaging())
    try image.pack(version: version, home: "/Users/builder")
    let mount = root.url.appending(path: "mount")
    try image.unpack(
      installed: WineVersion(id: "macfixes-11.30-build1", has: []), mountPoint: mount)
    let manager = FileManager.default
    #expect(
      manager.fileExists(atPath: image.folder.appending(path: "drive_c/Games/Drift/Drift.exe").path)
    )
    #expect(!manager.fileExists(atPath: image.folder.appending(path: ".metadata_never_index").path))
    #expect(!manager.fileExists(atPath: image.image.path))
    #expect(!manager.fileExists(atPath: image.record.path))
    #expect(!FolderImaging().isAttached(at: mount))
  }

  /// @see docs/modules/wine/prefix.md § "The prefix"
  @Test func unpackingRefusesAnotherMajorVersion() throws {
    let root = try TemporaryFolder()
    let sharedSupport = try root.folder("Contents/SharedSupport")
    _ = try makePrefix(in: sharedSupport, home: "/Users/builder")
    let image = PrefixImage(sharedSupport: sharedSupport, imaging: FolderImaging())
    try image.pack(version: version, home: "/Users/builder")
    #expect(throws: WineError.self) {
      try image.unpack(
        installed: WineVersion(id: "macfixes-12.1-build1", has: []),
        mountPoint: root.url.appending(path: "mount"))
    }
    #expect(FileManager.default.fileExists(atPath: image.image.path))
  }
}

/// @see docs/internals/wine.md § "The session at launch"
@Suite struct LaunchPlaceTests {
  @Test func attachesAtAFixedPathForTheApp() throws {
    let caches = try TemporaryFolder()
    let place = WineLaunchPlace(appID: "com.example.drift", caches: caches.url)
    #expect(place.prefix.path(percentEncoded: false).hasSuffix("/wine/com.example.drift/prefix/"))
    #expect(place.appLink.path(percentEncoded: false).hasSuffix("/wine/com.example.drift/app"))
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - with no caches folder given, it's found from `HOME`
  @Test func defaultsToWrappasCachesFolderInHOME() throws {
    let place = try WineLaunchPlace(
      appID: "com.example.drift", environment: ["HOME": "/Users/someone-else"])
    #expect(
      place.folder.path(percentEncoded: false)
        == "/Users/someone-else/Library/Caches/wrappa/wine/com.example.drift/")
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - a `HOME` that's missing or relative is refused
  @Test(arguments: [[:], ["HOME": ""], ["HOME": "relative/home"]])
  func aMissingOrRelativeHOMEIsRefused(_ environment: [String: String]) {
    #expect(throws: WineError.self) {
      try WineLaunchPlace(appID: "com.example.drift", environment: environment)
    }
  }

  @Test func remakesTheAppLinkToTheAppsContents() throws {
    let root = try TemporaryFolder()
    let place = WineLaunchPlace(appID: "com.example.drift", caches: root.url)
    let first = try root.folder("First.app/Contents")
    let moved = try root.folder("Moved.app/Contents")
    try place.placeAppLink(to: first)
    try place.placeAppLink(to: moved)
    let target = try FileManager.default.destinationOfSymbolicLink(atPath: place.appLink.path)
    // The path as given, with no trailing `/`, and `/private` kept where it's written.
    #expect(target == String(moved.path(percentEncoded: false).dropLast()))
    place.removeAppLink()
    #expect(!FileManager.default.fileExists(atPath: place.appLink.path))
  }

  /// @see docs/modules/wine/prefix.md § "Shadows"
  @Test func namesTheShadowByTheImagesHash() {
    let record = PrefixRecord(
      wine: .init(version: "macfixes-11.23-build4", has: []), imageSHA256: "4c13ab")
    let shadow = WineLaunchPlace.shadow(
      for: record, prefixData: URL(fileURLWithPath: "/store/contents"))
    #expect(shadow.path == "/store/contents/shadow/4c13ab.shadow")
  }
}

/// The folder stand-in keeps writes in its shadow, as a real one does.
///
/// @see docs/testing.md § "Testing Wine"
@Suite struct FolderImagingTests {
  @Test func keepsWritesInTheShadowAcrossAttaches() throws {
    let root = try TemporaryFolder()
    let source = try root.folder("source")
    try write("a", to: source.appending(path: "a.txt"))
    let imaging = FolderImaging()
    let image = root.url.appending(path: "prefix.dmg")
    try imaging.makeImage(of: source, at: image)
    let mount = root.url.appending(path: "mount", directoryHint: .isDirectory)
    let shadow = root.url.appending(path: "data/shadow/x.shadow")
    try imaging.attach(image, shadow: shadow, at: mount)
    #expect(imaging.isAttached(at: mount))
    #expect(throws: WineError.self) { try imaging.attach(image, shadow: shadow, at: mount) }
    try write("b", to: mount.appending(path: "b.txt"))
    #expect(imaging.detach(mount))
    #expect(!imaging.isAttached(at: mount))
    try imaging.attach(image, shadow: shadow, at: mount)
    #expect(FileManager.default.fileExists(atPath: mount.appending(path: "b.txt").path))
    imaging.detach(mount)
    // Without the shadow, the image as made.
    try imaging.attach(image, shadow: nil, at: mount)
    #expect(!FileManager.default.fileExists(atPath: mount.appending(path: "b.txt").path))
    imaging.detach(mount)
  }
}
