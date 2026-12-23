import Foundation
import Testing

@_spi(Testing) @testable import WineKit

func linkTarget(at url: URL) -> String? {
  try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
}

func text(at url: URL) -> String? {
  try? String(contentsOf: url, encoding: .utf8)
}

/// @see docs/modules/wine/drives-and-links.md § "Drives"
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

  /// A prefix that's there and a store that isn't yet still share their folders: neither
  /// loses `/private`, as Foundation's `standardizedFileURL` takes it off the one there.
  @Test func aStoreNotYetMadeIsReachedFromAPrefixInAPrivateFolder() throws {
    let home = try TemporaryFolder()
    let real = try #require(realpath(home.url.path, nil))
    defer { free(real) }
    let root = URL(fileURLWithPath: String(cString: real))
    let prefix = root.appending(path: "prefix")
    try FileManager.default.createDirectory(
      at: prefix.appending(path: "dosdevices"), withIntermediateDirectories: true)
    #expect(
      WineDrive.linkTo(root.appending(path: "stores/x"), fromPrefix: prefix) == "../../stores/x")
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
    // The letter is blocked again, as WINE::PREFIX --create left it.
    #expect(linkTarget(at: placed) == PrefixSetup.blocked)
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

/// @see docs/modules/wine/drives-and-links.md § "Links"
@Suite struct LinkTests {
  @Test func aFolderLinkSeedsAnEmptyStoreAndPutsTheFolderBack() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    let documents = try root.folder("prefix/drive_c/users/wrappa/Documents")
    try write("defaults", to: documents.appending(path: "settings.ini"))
    let store = root.url.appending(path: "store/saves")
    let link = try WineLink(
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
    #expect(
      link.target
        == .files(folder: String(folder.path(percentEncoded: false).dropLast()), pattern: "*.ini"))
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

  /// The build's `IJI.INI` and the store's `iji.ini` are one file: the store's name wins,
  /// as its copy does.
  @Test func aFilePatternLinkMatchesNamesWithoutCase() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("prefix/drive_c/Iji")
    try write("built", to: folder.appending(path: "IJI.INI"))
    let store = try root.folder("store")
    try write("the person's", to: store.appending(path: "iji.ini"))
    let link = WineLink(
      source: store, target: folder.appending(path: "*.ini"),
      setAside: root.url.appending(path: "aside"))
    try link.place()
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["iji.ini"])
    #expect(linkTarget(at: folder.appending(path: "iji.ini")) != nil)
    #expect(text(at: folder.appending(path: "iji.ini")) == "the person's")
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.path) == ["iji.ini"])

    // Written afresh under the build's name, it replaces the store's copy, keeping its name.
    try FileManager.default.removeItem(at: folder.appending(path: "iji.ini"))
    try write("newer", to: folder.appending(path: "IJI.INI"))
    try link.remove()
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.path) == ["iji.ini"])
    #expect(text(at: store.appending(path: "iji.ini")) == "newer")
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["IJI.INI"])
    #expect(text(at: folder.appending(path: "IJI.INI")) == "built")
  }

  /// A program that put a folder of its own in place of the link wrote what's in it
  /// newest: it goes into the store, as a file written afresh does.
  @Test func aFolderAProgramReplacedGoesToTheStore() throws {
    let root = try TemporaryFolder()
    let documents = try root.folder("prefix/drive_c/Saves")
    try write("defaults", to: documents.appending(path: "settings.ini"))
    let store = try root.folder("store")
    try write("older", to: store.appending(path: "save1.dat"))
    let link = WineLink(
      source: store, target: documents, setAside: root.url.appending(path: "aside"))
    try link.place()
    try FileManager.default.removeItem(at: documents)
    try write("newer", to: documents.appending(path: "save1.dat"))
    try write("made", to: documents.appending(path: "save2.dat"))
    try link.remove()
    #expect(text(at: store.appending(path: "save1.dat")) == "newer")
    #expect(text(at: store.appending(path: "save2.dat")) == "made")
    #expect(linkTarget(at: documents) == nil)
    #expect(text(at: documents.appending(path: "settings.ini")) == "defaults")
    #expect(text(at: documents.appending(path: "save2.dat")) == nil)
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

/// @see docs/modules/wine/drives-and-links.md § "The module's own links"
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

/// @see docs/modules/wine/drives-and-links.md § "Links" - a folder in the app, never collected into
@Suite struct ReadOnlyLinkTests {
  @Test func aLinkThatDoesntCollectLeavesWhatAProgramWroteWhereItIs() throws {
    let root = try TemporaryFolder()
    let folder = try root.folder("prefix/drive_c/Iji")
    let source = try root.folder("app/defaults")
    try write("shipped", to: source.appending(path: "iji.ini"))
    let link = WineLink(
      source: source, target: folder.appending(path: "*.ini"),
      setAside: root.url.appending(path: "aside"), seeds: false, collects: false)
    try link.place()
    try write("new", to: folder.appending(path: "new.ini"))
    #expect(try link.collectNewFiles().isEmpty)
    try link.remove()
    #expect(!FileManager.default.fileExists(atPath: source.appending(path: "new.ini").path))
    #expect(text(at: source.appending(path: "iji.ini")) == "shipped")
  }
}

/// @see docs/modules/wine/drives-and-links.md § "Windows paths" - exactly: never out of the prefix
@Suite struct WindowsPathTests {
  @Test func readsTheLetterAndFoldersWithDotsWorkedOut() throws {
    let read = try WindowsPath.read(#"wine://D:\a\.\b\..\c/d"#)
    #expect(read == WindowsPath(letter: "d", segments: ["a", "c", "d"]))
    #expect(try WindowsPath.read("setup.exe") == nil)
  }

  @Test func refusesAPathThatClimbsAboveItsDrive() {
    #expect(throws: WineError.self) { try WindowsPath.read(#"C:\..\..\..\Users"#) }
    #expect(throws: WineError.self) { try WindowsPath.read(#"C:\a\..\..\b"#) }
    #expect(throws: WineError.self) {
      try WineLink(
        source: URL(fileURLWithPath: "/tmp/s"), windowsTarget: #"C:\..\x"#,
        prefix: URL(fileURLWithPath: "/tmp/p"), setAside: URL(fileURLWithPath: "/tmp/a"))
    }
  }
}
