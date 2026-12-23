import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// @see docs/internals/wine.md § "Running Wine"
@Suite struct WineSessionTests {
  @Test func twoValuesFromOneFolderShareTheState() throws {
    let root = try TemporaryFolder()
    let folder = root.url.appending(path: "session")
    let one = WineSession(folder: folder)
    let other = WineSession(folder: folder)
    try one.update { $0.drives.append(WineDrive(letter: "d", link: "/Volumes/Drift")) }
    #expect(try other.read().drives.map(\.letter) == ["d"])
    try other.update { $0.registrySaved["user.reg"] = 12 }
    #expect(try one.read().registrySaved == ["user.reg": 12])
  }

  @Test func closingUndoesWhatWasPlacedAndDetaches() throws {
    let root = try TemporaryFolder()
    let imaging = FolderImaging()
    let source = try root.folder("source")
    try write("x", to: source.appending(path: "drive_c/Saves/a.sav"))
    let image = root.url.appending(path: "prefix.dmg")
    try imaging.makeImage(of: source, at: image)
    let mount = root.url.appending(path: "mount", directoryHint: .isDirectory)
    let session = WineSession(folder: root.url.appending(path: "session"))
    try session.attach(
      image, shadow: root.url.appending(path: "shadow/x.shadow"), at: mount, imaging: imaging)
    let store = root.url.appending(path: "store")
    try session.place(
      WineLink(
        source: store, target: mount.appending(path: "drive_c/Saves"),
        setAside: root.url.appending(path: "aside")))
    try session.place(WineDrive(letter: "e", link: "/Volumes/Drift"), in: mount)
    // Another process, reading the same folder, closes it.
    let later = WineSession(folder: root.url.appending(path: "session"))
    #expect(try later.read().links.count == 1)
    #expect(try later.close(prefix: mount, imaging: imaging, wine: noWine(in: root)))
    #expect(try later.read().isEmpty)
    #expect(!imaging.isAttached(at: mount))
    #expect(text(at: store.appending(path: "a.sav")) == "x")
    let shadow = root.url.appending(path: "shadow/x.shadow")
    #expect(linkTarget(at: shadow.appending(path: "drive_c/Saves")) == nil)
    #expect(linkTarget(at: shadow.appending(path: "dosdevices/e:")) == PrefixSetup.blocked)
    #expect(text(at: shadow.appending(path: "drive_c/Saves/a.sav")) == "x")
  }

  @Test func afterACrashTheNextLaunchCollectsNewFilesFirst() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("prefix/drive_c/Iji")
    let store = try root.folder("store")
    let session = WineSession(folder: root.url.appending(path: "session"))
    try session.place(
      WineLink(
        source: store, target: folder.appending(path: "*.sav"),
        setAside: root.url.appending(path: "aside")))
    try write("made", to: folder.appending(path: "b.sav"))
    // The launch was killed: the next one reads what it left.
    let next = WineSession(folder: root.url.appending(path: "session"))
    #expect(try next.collectNewFiles() == ["b.sav"])
    #expect(text(at: store.appending(path: "b.sav")) == "made")
  }
}

/// The processes of a Wine that isn't running: a Wine folder nothing runs from.
private func noWine(in root: TemporaryFolder) -> WineProcesses {
  WineProcesses(
    wineFolder: root.url.appending(path: "no-wine/wine"),
    prefix: root.url.appending(path: "no-wine/prefix"))
}

private func setMode(_ url: URL, _ mode: Int) throws {
  try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
}

/// A session with a file-pattern link placed: the build's `iji.ini` in the prefix, the
/// person's in the store.
private struct IjiSession {
  let root: TemporaryFolder
  let prefix: URL
  let folder: URL
  let store: URL
  let aside: URL
  let sessionFolder: URL
  let session: WineSession
  let link: WineLink

  init() throws {
    root = try TemporaryFolder()
    prefix = try root.folder("prefix")
    folder = try root.folder("prefix/drive_c/Iji")
    try write("built default", to: folder.appending(path: "iji.ini"))
    store = try root.folder("store")
    try write("player's save", to: store.appending(path: "iji.ini"))
    aside = root.url.appending(path: "aside", directoryHint: .isDirectory)
    sessionFolder = root.url.appending(path: "session", directoryHint: .isDirectory)
    session = WineSession(folder: sessionFolder)
    link = WineLink(source: store, target: folder.appending(path: "*.ini"), setAside: aside)
    try session.place(link)
  }

  /// A registry layer composed over the prefix's `user.reg`, recorded in the session.
  func composeLayer() throws -> (URL, RegistryComposition) {
    try write(
      """
      WINE REGISTRY Version 2
      ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

      [Software\\\\Drift] 1700000000
      "Volume"=dword:00000001

      """, to: prefix.appending(path: "user.reg"))
    let layerFile = root.url.appending(path: "layers/registry.reg")
    try write(
      """
      REGEDIT4

      [HKEY_CURRENT_USER\\Software\\Drift]
      "Volume"=dword:00000002

      """, to: layerFile)
    var registry = try PrefixRegistry(prefix: prefix)
    let composition = try RegistryLayers.compose(
      [RegistryLayer(file: layerFile, owns: [.key(#"HKCU\Software\Drift"#)])], into: &registry)
    try registry.write(to: prefix)
    try session.update { $0.registry = composition }
    return (layerFile, composition)
  }
}

/// A Wine session's state is saved after each of its steps, so a launch killed at any
/// point leaves the next one what it needs, and never loses a person's file.
///
/// @see docs/modules/wine/drives-and-links.md § "Links"
@Suite struct ClosingTests {
  /// A close killed after putting the build's file back, before its record went: the
  /// next launch never takes the build's file for the person's.
  @Test func aCloseKilledAfterPuttingBackNeverOverwritesTheStore() throws {
    let iji = try IjiSession()
    try iji.link.removeLinks()
    try iji.session.update { $0.links[0].stage = .removing }
    try iji.link.putBack()
    #expect(text(at: iji.folder.appending(path: "iji.ini")) == "built default")

    let next = WineSession(folder: iji.sessionFolder)
    #expect(try next.collectNewFiles().isEmpty)
    #expect(text(at: iji.store.appending(path: "iji.ini")) == "player's save")
    #expect(try next.close(prefix: nil, imaging: FolderImaging(), wine: noWine(in: iji.root)))
    #expect(text(at: iji.store.appending(path: "iji.ini")) == "player's save")
    #expect(try next.read().isEmpty)
  }

  @Test func aFailedPutBackIsKeptAndItsFilesAreNeverCollected() throws {
    let iji = try IjiSession()
    try setMode(iji.aside, 0o555)
    defer { try? setMode(iji.aside, 0o755) }
    #expect(throws: WineError.self) {
      try iji.session.close(prefix: nil, imaging: FolderImaging(), wine: noWine(in: iji.root))
    }
    #expect(try iji.session.read().links.map(\.stage) == [.removing])

    // Put back by half, by hand: still never taken for a file the program made.
    try setMode(iji.aside, 0o755)
    try FileManager.default.moveItem(
      at: iji.aside.appending(path: "iji.ini"), to: iji.folder.appending(path: "iji.ini"))
    let next = WineSession(folder: iji.sessionFolder)
    #expect(try next.collectNewFiles().isEmpty)
    #expect(text(at: iji.store.appending(path: "iji.ini")) == "player's save")
    #expect(try next.close(prefix: nil, imaging: FolderImaging(), wine: noWine(in: iji.root)))
    #expect(try next.read().isEmpty)
    #expect(text(at: iji.folder.appending(path: "iji.ini")) == "built default")
    #expect(linkTarget(at: iji.folder.appending(path: "iji.ini")) == nil)
    #expect(text(at: iji.store.appending(path: "iji.ini")) == "player's save")
  }

  /// A launch killed while Wine ran: the next one, once it has attached the image
  /// again, splits the registry, collects new files, then removes the links.
  ///
  /// @see docs/modules/wine/prefix.md § "At launch"
  @Test func theNextLaunchRecoversAnUnclosedSession() throws {
    let iji = try IjiSession()
    let (layerFile, _) = try iji.composeLayer()
    var registry = try PrefixRegistry(prefix: iji.prefix)
    try registry.set(#"HKCU\Software\Drift"#, "Volume", .dword(3))
    try registry.write(to: iji.prefix)
    try write("made", to: iji.folder.appending(path: "new.ini"))

    let next = WineSession(folder: iji.sessionFolder)
    #expect(try next.recover(prefix: iji.prefix, wine: noWine(in: iji.root)) == ["new.ini"])
    let state = try next.read()
    #expect(state.registry == nil)
    #expect(state.links.isEmpty)
    #expect(text(at: layerFile)?.contains(#""Volume"=dword:00000003"#) == true)
    #expect(text(at: iji.store.appending(path: "new.ini")) == "made")
    #expect(text(at: iji.store.appending(path: "iji.ini")) == "player's save")
    #expect(text(at: iji.folder.appending(path: "iji.ini")) == "built default")
    #expect(linkTarget(at: iji.folder.appending(path: "iji.ini")) == nil)
  }

  /// @see docs/modules/wine/registry.md § "Registry layers"
  @Test func aFailedSplitKeepsTheComposition() throws {
    let iji = try IjiSession()
    let (_, composition) = try iji.composeLayer()
    try FileManager.default.removeItem(at: iji.prefix.appending(path: "user.reg"))
    #expect(throws: WineError.self) {
      try iji.session.close(
        prefix: iji.prefix, imaging: FolderImaging(), wine: noWine(in: iji.root))
    }
    let state = try iji.session.read()
    #expect(state.registry == composition)
    #expect(state.links.isEmpty)
  }

  @Test func aDetachThatCantTellKeepsTheAttachment() throws {
    struct CantTell: DiskImaging {
      func makeImage(of folder: URL, at image: URL) throws {}
      func attach(_ image: URL, shadow: URL?, at mountPoint: URL) throws {}
      func detach(_ mountPoint: URL, image: URL?) throws -> Bool {
        throw WineError("hdiutil info failed")
      }
      func isAttached(at mountPoint: URL) -> Bool { true }
    }
    let root = try TemporaryFolder()
    let session = WineSession(folder: root.url.appending(path: "session"))
    let mount = root.url.appending(path: "mount", directoryHint: .isDirectory)
    try session.attach(
      root.url.appending(path: "prefix.dmg"), shadow: nil, at: mount, imaging: CantTell())
    #expect(throws: WineError.self) {
      try session.close(prefix: mount, imaging: CantTell(), wine: noWine(in: root))
    }
    #expect(try session.read().attached?.mountPoint == mount.path(percentEncoded: false))
  }

  /// @see docs/modules/wine/running-programs.md § "Sharing a Wine server" - the image is detached once
  /// nothing else of Wine's needs it
  @Test func closingRefusesWhileWineRuns() async throws {
    let wine = try FakeWine()
    let imaging = FolderImaging()
    let source = try wine.root.folder("source")
    try write("x", to: source.appending(path: "drive_c/a.txt"))
    let image = wine.root.url.appending(path: "prefix.dmg")
    try imaging.makeImage(of: source, at: image)
    let mount = wine.root.url.appending(path: "mount", directoryHint: .isDirectory)
    let session = WineSession(folder: wine.root.url.appending(path: "session"))
    try session.attach(image, shadow: nil, at: mount, imaging: imaging)
    let game = try wine.startProgram("game.exe")
    let processes = WineProcesses(wine.installation)
    let error = #expect(throws: WineError.self) {
      try session.close(prefix: mount, imaging: imaging, wine: processes)
    }
    #expect(error?.description.contains("game.exe") == true)
    #expect(imaging.isAttached(at: mount))
    kill(game, SIGKILL)
    #expect(await wine.waitForEnd(game))
    #expect(try session.close(prefix: mount, imaging: imaging, wine: processes))
    #expect(!imaging.isAttached(at: mount))
  }

  /// A link that failed partway through being placed is recorded, so it's cleaned up,
  /// and nothing in its folder is taken for a file a program made.
  @Test func aHalfPlacedLinkIsRecordedAndCleanedUp() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("prefix/drive_c/Iji")
    try write("built", to: folder.appending(path: "a.ini"))
    let locked = try root.folder("locked")
    try setMode(locked, 0o555)
    defer { try? setMode(locked, 0o755) }
    let session = WineSession(folder: root.url.appending(path: "session"))
    let link = WineLink(
      source: locked.appending(path: "store"), target: folder.appending(path: "*.ini"),
      setAside: root.url.appending(path: "aside"))
    #expect(throws: (any Error).self) { try session.place(link) }
    #expect(try session.read().links.map(\.stage) == [.placing])
    #expect(try session.collectNewFiles().isEmpty)
    #expect(try session.close(prefix: nil, imaging: FolderImaging(), wine: noWine(in: root)))
    #expect(try session.read().isEmpty)
    #expect(text(at: folder.appending(path: "a.ini")) == "built")
  }

  @Test func aFailedSaveIsReported() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("session")
    let session = WineSession(folder: folder)
    try session.update { $0.drives.append(WineDrive(letter: "d", link: "/Volumes/Drift")) }
    try setMode(folder, 0o555)
    defer { try? setMode(folder, 0o755) }
    #expect(throws: (any Error).self) {
      try session.update { $0.registrySaved["user.reg"] = 1 }
    }
  }
}
