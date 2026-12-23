import Foundation
import Testing

@testable import WineKit

/// A prefix as `wineboot` leaves one: C: and Z: in `dosdevices`, the profiles' folders
/// linked to a home outside it.
private func bootedPrefix(in root: TemporaryFolder) throws -> URL {
  let prefix = try root.folder("Contents/SharedSupport/wine-prefix")
  let home = try root.folder("home")
  let devices = try root.folder("Contents/SharedSupport/wine-prefix/dosdevices")
  _ = try root.folder("Contents/SharedSupport/wine-prefix/drive_c/windows")
  let manager = FileManager.default
  try manager.createSymbolicLink(
    atPath: devices.appending(path: "c:").path, withDestinationPath: "../drive_c")
  try manager.createSymbolicLink(
    atPath: devices.appending(path: "z:").path, withDestinationPath: "/")
  for profile in ["wrappa", "Default"] {
    let folder = try root.folder("Contents/SharedSupport/wine-prefix/drive_c/users/\(profile)")
    try manager.createSymbolicLink(
      atPath: folder.appending(path: "Documents").path, withDestinationPath: home.path)
  }
  try manager.createSymbolicLink(
    atPath: prefix.appending(path: "drive_c/windows/inside").path,
    withDestinationPath: "../users")
  try write(
    "WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n",
    to: prefix.appending(path: "user.reg"))
  try write(
    "WINE REGISTRY Version 2\n;; All keys relative to \\\\Machine\n\n#arch=win64\n",
    to: prefix.appending(path: "system.reg"))
  try write(
    "WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\.Default\n\n#arch=win64\n",
    to: prefix.appending(path: "userdef.reg"))
  return prefix
}

/// @see docs/modules/wine/prefix.md § "The prefix"
@Suite struct PrefixSetupTests {
  @Test func everyLinkOutOfThePrefixIsRemovedAndAProfileFolderMadePlain() throws {
    let root = try TemporaryFolder()
    let prefix = try bootedPrefix(in: root)
    let removed = try PrefixSetup.removeLinksOut(of: prefix)
    #expect(
      removed == [
        "dosdevices/z:", "drive_c/users/Default/Documents", "drive_c/users/wrappa/Documents",
      ])
    for profile in ["wrappa", "Default"] {
      let documents = prefix.appending(path: "drive_c/users/\(profile)/Documents")
      #expect(linkTarget(at: documents) == nil)
      var folder: ObjCBool = false
      #expect(FileManager.default.fileExists(atPath: documents.path, isDirectory: &folder))
      #expect(folder.boolValue)
    }
    #expect(linkTarget(at: prefix.appending(path: "dosdevices/c:")) == "../drive_c")
    #expect(linkTarget(at: prefix.appending(path: "drive_c/windows/inside")) == "../users")
  }

  /// A link to a place in the prefix not made yet, written as its real path, leads
  /// inside however the prefix is given: `/var/…` or `/private/var/…`.
  @Test func aLinkToWhatIsntThereYetInThePrefixStays() throws {
    let root = try TemporaryFolder()
    let prefix = try bootedPrefix(in: root)
    let real = try #require(realpath(prefix.path, nil))
    defer { free(real) }
    let realPrefix = String(cString: real)
    try #require(realPrefix.hasPrefix("/private/"))
    try FileManager.default.createSymbolicLink(
      atPath: prefix.appending(path: "drive_c/windows/later").path,
      withDestinationPath: realPrefix + "/drive_c/later")
    let given = URL(fileURLWithPath: String(realPrefix.dropFirst("/private".count)))
    let removed = try PrefixSetup.removeLinksOut(of: given)
    #expect(!removed.contains("drive_c/windows/later"))
    #expect(linkTarget(at: prefix.appending(path: "drive_c/windows/later")) != nil)
  }

  @Test func everyLetterButCIsBlockedAtBothNames() throws {
    let root = try TemporaryFolder()
    let prefix = try bootedPrefix(in: root)
    try PrefixSetup.blockLetters(in: prefix)
    let devices = prefix.appending(path: "dosdevices")
    #expect(linkTarget(at: devices.appending(path: "c:")) == "../drive_c")
    #expect(linkTarget(at: devices.appending(path: "c::")) == nil)
    for letter in ["a", "d", "z"] {
      #expect(linkTarget(at: devices.appending(path: "\(letter):")) == "blocked")
      #expect(linkTarget(at: devices.appending(path: "\(letter)::")) == "blocked")
    }
  }

  @Test func finishingWritesTheDefaultsAndTheAppLink() throws {
    let root = try TemporaryFolder()
    let prefix = try bootedPrefix(in: root)
    let sharedSupport = prefix.deletingLastPathComponent()
    try PrefixSetup.finish(prefix: prefix, sharedSupport: sharedSupport)
    let user = try #require(text(at: prefix.appending(path: "user.reg")))
    #expect(user.contains(#""EmulateModeset"="Y""#))
    #expect(user.contains(#""ShowCrashDialog"=dword:00000000"#))
    #expect(user.contains(#""winemenubuilder.exe"="""#))
    #expect(linkTarget(at: sharedSupport.appending(path: "app")) == "..")
    #expect(linkTarget(at: prefix.appending(path: "dosdevices/z:")) == "blocked")
  }
}
