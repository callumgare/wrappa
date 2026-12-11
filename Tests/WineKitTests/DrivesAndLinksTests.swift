import Foundation
import Testing

@_spi(Testing) @testable import WineKit

private func linkTarget(at url: URL) -> String? {
  try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
}

private func text(at url: URL) -> String? {
  try? String(contentsOf: url, encoding: .utf8)
}

/// @see docs/modules/wine.md § "Drives"
@Suite struct DriveTests {
  @Test func aFolderInThePrefixIsLinkedInsideIt() {
    #expect(WineDrive.linkInPrefix(#"C:\discs\disc-1"#) == "../drive_c/discs/disc-1")
  }

  @Test func aFolderElsewhereInTheAppIsLinkedThroughTheAppLink() {
    #expect(
      WineDrive.linkInApp("SharedSupport/discs/disc-1") == "../../app/SharedSupport/discs/disc-1")
  }

  @Test func aStoreIsReachedByARelativeLink() throws {
    let home = try TemporaryFolder()
    let prefix = home.url.appending(path: "Library/Caches/wrappa/wine/com.example.a/prefix")
    let store = home.url.appending(path: "Library/Application Support/wrappa/stores/x/contents")
    let relative = WineDrive.linkTo(store, fromPrefix: prefix)
    #expect(
      relative == "../../../../../../Application Support/wrappa/stores/x/contents")
  }

  @Test func placingADriveLinksItAndRecordsACDROM() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("SharedSupport/wine-prefix")
    let disc = try root.folder("SharedSupport/wine-prefix/drive_c/discs/disc-1")
    try write("setup", to: disc.appending(path: "setup.exe"))
    let drive = WineDrive(
      letter: "D", link: WineDrive.linkInPrefix(#"C:\discs\disc-1"#), cdrom: true)
    try drive.place(in: prefix)
    let placed = prefix.appending(path: "dosdevices/d:")
    #expect(linkTarget(at: placed) == "../drive_c/discs/disc-1")
    #expect(text(at: placed.appending(path: "setup.exe")) == "setup")
    let registry = try PrefixRegistry(prefix: prefix)
    #expect(registry.value(WineDrive.drivesKey, "d:") == .string("cdrom"))

    // The same letter again, not a CD-ROM, replaces it.
    try WineDrive(letter: "d", link: "/Volumes/Other").place(in: prefix)
    #expect(linkTarget(at: placed) == "/Volumes/Other")
    #expect(try PrefixRegistry(prefix: prefix).value(WineDrive.drivesKey, "d:") == nil)

    try drive.remove(from: prefix)
    #expect(linkTarget(at: placed) == nil)
  }

  @Test func writesTheLabelAndSerialWithNoLineBreak() throws {
    let root = try TemporaryFolder()
    try WineDrive(letter: "d", link: "x", label: "DRIFT", serial: "1a2b3c").writeLabelAndSerial(
      in: root.url)
    #expect(text(at: root.url.appending(path: ".windows-label")) == "DRIFT")
    #expect(text(at: root.url.appending(path: ".windows-serial")) == "001A2B3C")
    #expect(throws: WineError.self) { try WineDrive.serial("123456789") }
    #expect(throws: WineError.self) { try WineDrive.serial("xyz") }
  }
}

/// @see docs/modules/wine.md § "Links"
@Suite struct LinkTests {
  @Test func aFolderLinkSeedsAnEmptyStoreAndPutsTheFolderBack() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    let documents = try root.folder("prefix/drive_c/users/wrappa/Documents")
    try write("defaults", to: documents.appending(path: "settings.ini"))
    let store = root.url.appending(path: "store/saves")
    let link = WineLink(
      source: store, windowsTarget: #"C:\users\wrappa\Documents"#, prefix: prefix,
      setAside: root.url.appending(path: "aside/1"))
    // Through dosdevices, as Wine reaches it.
    try FileManager.default.createDirectory(
      at: prefix.appending(path: "dosdevices"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: prefix.appending(path: "dosdevices/c:").path, withDestinationPath: "../drive_c")
    try link.place()
    #expect(text(at: store.appending(path: "settings.ini")) == "defaults")
    #expect(linkTarget(at: prefix.appending(path: "drive_c/users/wrappa/Documents")) != nil)
    try write("saved", to: documents.appending(path: "save1.dat"))
    #expect(text(at: store.appending(path: "save1.dat")) == "saved")

    try link.remove()
    #expect(linkTarget(at: documents) == nil)
    #expect(text(at: documents.appending(path: "settings.ini")) == "defaults")
    #expect(text(at: documents.appending(path: "save1.dat")) == nil)
  }

  @Test func aFolderLinkLeavesAStoreWithFilesAsItIs() throws {
    let root = try TemporaryFolder()
    let target = try root.folder("prefix/drive_c/Saves")
    try write("defaults", to: target.appending(path: "settings.ini"))
    let store = try root.folder("store")
    try write("the person's", to: store.appending(path: "settings.ini"))
    let link = WineLink(source: store, target: target, setAside: root.url.appending(path: "aside"))
    try link.place()
    #expect(text(at: target.appending(path: "settings.ini")) == "the person's")
  }

  @Test func aFilePatternLinkLinksMatchingFilesAndTheStoresCopyWins() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("prefix/drive_c/Iji")
    try write("built", to: folder.appending(path: "iji.ini"))
    try write("built", to: folder.appending(path: "Other.INI"))
    try write("game", to: folder.appending(path: "Iji.exe"))
    let store = try root.folder("store")
    try write("the person's", to: store.appending(path: "iji.ini"))
    try write("an older save", to: store.appending(path: "keys.ini"))
    let link = WineLink(
      source: store, target: folder.appending(path: "*.ini"),
      setAside: root.url.appending(path: "aside"))
    #expect(link.target == .files(folder: folder.standardizedFileURL.path, pattern: "*.ini"))
    try link.place()
    #expect(text(at: folder.appending(path: "iji.ini")) == "the person's")
    #expect(linkTarget(at: folder.appending(path: "iji.ini")) != nil)
    // One the store hasn't got is filled from the prefix's, matched without case.
    #expect(text(at: store.appending(path: "Other.INI")) == "built")
    #expect(text(at: folder.appending(path: "keys.ini")) == "an older save")
    #expect(linkTarget(at: folder.appending(path: "Iji.exe")) == nil)

    // A file the program makes new is moved into the store when the session closes.
    try write("new", to: folder.appending(path: "new.ini"))
    try link.remove()
    #expect(text(at: store.appending(path: "new.ini")) == "new")
    #expect(text(at: folder.appending(path: "iji.ini")) == "built")
    #expect(linkTarget(at: folder.appending(path: "iji.ini")) == nil)
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "keys.ini").path))
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "new.ini").path))
  }

  @Test func aFileAProgramReplacedGoesToTheStore() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("prefix/drive_c/Iji")
    let store = try root.folder("store")
    try write("old", to: store.appending(path: "a.sav"))
    let link = WineLink(
      source: store, target: folder.appending(path: "*.sav"),
      setAside: root.url.appending(path: "aside"))
    try link.place()
    // Saved by writing a new file and renaming it over the link.
    try FileManager.default.removeItem(at: folder.appending(path: "a.sav"))
    try write("newer", to: folder.appending(path: "a.sav"))
    #expect(try link.collectNewFiles() == ["a.sav"])
    #expect(text(at: store.appending(path: "a.sav")) == "newer")
    #expect(linkTarget(at: folder.appending(path: "a.sav")) != nil)
  }
}

/// @see docs/modules/wine.md § "The module's own links"
@Suite struct SessionTempTests {
  @Test func linksWindowsTempAndTheUsersTempUnseeded() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    let windowsTemp = try root.folder("prefix/dosdevices/c:/windows/temp")
    try write("installer's", to: windowsTemp.appending(path: "left.tmp"))
    let temp = root.url.appending(path: "temp")
    let links = WineLink.sessionTemp(
      prefix: prefix, folder: temp, setAside: root.url.appending(path: "aside"))
    for link in links { try link.place() }
    #expect(linkTarget(at: windowsTemp) == temp.appending(path: "windows").path)
    #expect(
      linkTarget(at: prefix.appending(path: "dosdevices/c:/users/wrappa/Temp"))
        == temp.appending(path: "user").path)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: temp.appending(path: "windows").path)
        .isEmpty)
    for link in links { try link.remove() }
    #expect(text(at: windowsTemp.appending(path: "left.tmp")) == "installer's")
  }
}

/// @see docs/implementation-notes.md § "Testing Wine"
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
    #expect(try later.close(prefix: mount, imaging: imaging))
    #expect(try later.read().isEmpty)
    #expect(!imaging.isAttached(at: mount))
    #expect(text(at: store.appending(path: "a.sav")) == "x")
    let shadow = root.url.appending(path: "shadow/x.shadow")
    #expect(linkTarget(at: shadow.appending(path: "drive_c/Saves")) == nil)
    #expect(linkTarget(at: shadow.appending(path: "dosdevices/e:")) == nil)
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
