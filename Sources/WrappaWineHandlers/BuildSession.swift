import Foundation
import WineKit
import WrappaExtensionKit

/// Wine's session at build: `C:\windows\temp` and the user's `Temp` linked to a folder of
/// the session's own in the tree, and the drives at a path of the Mac's linked, while
/// it's open; all of it gone once it closes, before any layer
/// (docs/modules/wine.md § "The module's own links").
struct BuildSession: Sendable {
  let installation: WineInstallation

  /// `SharedSupport/.wine-session`: the session's record, its temporary folder and what
  /// its links set aside.
  var folder: URL {
    installation.sharedSupport.appending(path: ".wine-session", directoryHint: .isDirectory)
  }

  private var macDrivesFile: URL { folder.appending(path: "mac-drives.json") }

  /// Opens it: the temp links, then each drive at a path of the Mac's.
  func open(macDrives: [PrefixRecord.Drive]) throws {
    let manager = FileManager.default
    let prefix = installation.prefix
    guard manager.fileExists(atPath: prefix.path(percentEncoded: false)) else { return }
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let session = WineSession(folder: folder)
    for link in WineLink.sessionTemp(
      prefix: prefix, folder: folder.appending(path: "temp", directoryHint: .isDirectory),
      setAside: folder.appending(path: "set-aside", directoryHint: .isDirectory))
    {
      try session.place(link)
    }
    var placed: [String] = []
    for drive in macDrives {
      let link = WineDrive(letter: drive.letter, link: drive.path).linkURL(in: prefix)
      try? manager.removeItem(at: link)
      try manager.createDirectory(
        at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.createSymbolicLink(
        atPath: link.path(percentEncoded: false), withDestinationPath: drive.path)
      placed.append(link.path(percentEncoded: false))
      try JSONEncoder().encode(placed).write(to: macDrivesFile)
    }
  }

  /// Closes it, once Wine has stopped: the links removed and what they set aside put
  /// back, the drives' links removed, and its folder removed.
  func close() throws {
    let manager = FileManager.default
    guard manager.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
    if let data = try? Data(contentsOf: macDrivesFile),
      let links = try? JSONDecoder().decode([String].self, from: data)
    {
      for link in links { try? manager.removeItem(atPath: link) }
    }
    // What Wine's shutdown killed may take a moment to be gone, and the session refuses
    // to close while any of Wine's processes is there.
    let wine = WineProcesses(installation)
    for _ in 0..<100 where !wine.list().isEmpty { usleep(50_000) }
    try WineSession(folder: folder).close(
      prefix: installation.prefix, imaging: HDIUtilImaging(), wine: WineProcesses(installation))
    try manager.removeItem(at: folder)
  }

  /// The drives at a path of the Mac's, from the `mac-drives` state as carried.
  static func macDrives(_ json: JSONValue?) -> [PrefixRecord.Drive] {
    (json?.objectValue ?? [:]).keys.sorted().compactMap { letter in
      guard let drive = json?[letter], let path = drive["path"]?.stringValue else { return nil }
      return PrefixRecord.Drive(
        letter: letter, path: path, cdrom: drive["cdrom"]?.boolValue ?? false)
    }
  }
}
