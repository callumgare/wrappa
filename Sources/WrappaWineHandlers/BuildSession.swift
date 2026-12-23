import Darwin
import Foundation
import WineKit
import WrappaExtensionKit

/// Wine's session at build: `C:\windows\temp` and the user's `Temp` linked to a folder of
/// the session's own in the tree, and the drives at a path of the Mac's linked, while
/// it's open; all of it gone once it closes, before any layer
/// (docs/modules/wine/drives-and-links.md § "The module's own links").
struct BuildSession: Sendable {
  let installation: WineInstallation

  /// `SharedSupport/.wine-session`: the session's record, its temporary folder and what
  /// its links set aside.
  var folder: URL {
    installation.sharedSupport.appending(path: ".wine-session", directoryHint: .isDirectory)
  }

  private var macDrivesFile: URL { folder.appending(path: "mac-drives.json") }

  /// Opens it: the temp links, then each drive at a path of the Mac's. Off the pool, as
  /// the session's lock may be waited for.
  func open(macDrives: [PrefixRecord.Drive]) async throws {
    try await offThePool { try openNow(macDrives: macDrives) }
  }

  private func openNow(macDrives: [PrefixRecord.Drive]) throws {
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
      // Only the letter's blocked link, or a link to the drive's own path (one a session
      // made and a crash left), is replaced; anything else at its letter is refused rather
      // than lost. A wine::drive mount never lends that letter
      // (docs/modules/wine/drives-and-links.md § "A drive for some steps").
      if let left = try? manager.destinationOfSymbolicLink(atPath: link.path(percentEncoded: false))
      {
        guard left == drive.path || left == PrefixSetup.blocked else {
          throw WineError(
            "the drive \(drive.letter.uppercased()): at \(drive.path) can't be linked, as its "
              + "letter already links to \(left)")
        }
        try manager.removeItem(at: link)
      } else if manager.fileExists(atPath: link.path(percentEncoded: false)) {
        throw WineError(
          "the drive \(drive.letter.uppercased()): at \(drive.path) can't be linked, as "
            + "something that isn't a link is at its letter")
      }
      try manager.createDirectory(
        at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.createSymbolicLink(
        atPath: link.path(percentEncoded: false), withDestinationPath: drive.path)
      placed.append(link.path(percentEncoded: false))
      try JSONEncoder().encode(placed).write(to: macDrivesFile)
    }
  }

  /// Closes it, once Wine has stopped: the links removed and what they set aside put
  /// back, the drives' links removed, and its folder removed. Closing one that's closed
  /// does nothing, and two closing at once (a server's stop, and its program's end) take
  /// turns, the folder's `flock` held throughout. Off the pool, as it waits for the lock
  /// and for Wine's processes to be gone.
  func close() async throws {
    try await offThePool { try closeNow() }
  }

  private func closeNow() throws {
    let manager = FileManager.default
    let descriptor = Darwin.open(folder.path(percentEncoded: false), O_RDONLY)
    guard descriptor >= 0 else { return }
    defer { Darwin.close(descriptor) }
    flock(descriptor, LOCK_EX)
    // Closed while this one waited for the lock.
    guard manager.fileExists(atPath: folder.path(percentEncoded: false)) else {
      return
    }
    if let data = try? Data(contentsOf: macDrivesFile),
      let links = try? JSONDecoder().decode([String].self, from: data)
    {
      for link in links { try? WineDrive.block(URL(fileURLWithPath: link)) }
    }
    // What Wine's shutdown killed may take a moment to be gone, and the session refuses
    // to close while any of Wine's processes is there.
    let wine = WineProcesses(installation)
    var waits = 0
    while waits < 100, !wine.list().isEmpty {
      usleep(50_000)
      waits += 1
    }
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
