import DiskImages
import Foundation

/// A drive: a link in the prefix's `dosdevices` to a folder, and its type in the
/// registry.
///
/// docs/modules/wine/drives-and-links.md § "Drives"
public struct WineDrive: Codable, Sendable, Equatable {
  /// Its letter, lower-case.
  public var letter: String
  /// What its link leads to: a relative path for a folder in the prefix, in the app or a
  /// store; an absolute one for a path of the Mac's.
  public var link: String
  /// Whether Wine sees it as a CD-ROM.
  public var cdrom: Bool
  /// Its volume label, if it's given one.
  public var label: String?
  /// Its serial number, if it's given one.
  public var serial: String?
  /// What its letter linked to before it was placed, when it replaced a drive the image
  /// has (a launch's drive over a build's), which its removal puts back; nil when the
  /// letter was blocked.
  public var replaced: String?
  /// Whether the drive it replaced was a CD-ROM.
  public var replacedCDROM: Bool?

  /// A drive from its parts, its letter lower-cased, replacing nothing yet.
  public init(
    letter: String, link: String, cdrom: Bool = false, label: String? = nil,
    serial: String? = nil
  ) {
    self.letter = letter.lowercased()
    self.link = link
    self.cdrom = cdrom
    self.label = label
    self.serial = serial
  }

  /// The key a CD-ROM drive's type is in.
  public static let drivesKey = #"HKLM\Software\Wine\Drives"#

  /// A drive at a folder in the prefix: linked inside it, from `dosdevices`.
  /// `C:\discs\disc-1` is `../drive_c/discs/disc-1`.
  public static func linkInPrefix(_ windowsPath: String) -> String {
    let letter = windowsPath.prefix(1).lowercased()
    let drive = letter == "c" ? "drive_c" : "dosdevices/\(letter):"
    let rest = windowsPath.dropFirst(3).split(separator: "\\", omittingEmptySubsequences: true)
    return (["..", drive] + rest.map(String.init)).joined(separator: "/")
  }

  /// A drive at a folder elsewhere in the app, by its path in `Contents/`: linked through
  /// the `app` link beside the prefix. `SharedSupport/discs/disc-1` is
  /// `../../app/SharedSupport/discs/disc-1`.
  public static func linkInApp(_ pathInContents: String) -> String {
    let parts = pathInContents.split(separator: "/", omittingEmptySubsequences: true)
    return (["..", "..", "app"] + parts.map(String.init)).joined(separator: "/")
  }

  /// A drive at a folder at a fixed place relative to the prefix, such as a store's under
  /// the home folder: the relative path from the prefix's `dosdevices` to it.
  public static func linkTo(_ folder: URL, fromPrefix prefix: URL) -> String {
    relativePath(
      from: prefix.appending(path: "dosdevices", directoryHint: .isDirectory), to: folder)
  }

  /// The link in `dosdevices`.
  public func linkURL(in prefix: URL) -> URL {
    prefix.appending(path: "dosdevices/\(letter):")
  }

  /// Places the drive in a prefix: its link (replacing one of the same letter), and its
  /// type in the registry, whose files are written back.
  public func place(in prefix: URL) throws {
    let manager = FileManager.default
    let link = linkURL(in: prefix)
    try manager.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? manager.removeItem(at: link)
    try manager.createSymbolicLink(
      atPath: link.path(percentEncoded: false), withDestinationPath: self.link)
    var registry = try PrefixRegistry(prefix: prefix)
    try record(in: &registry)
    try registry.write(to: prefix, roots: [.machine])
  }

  /// Removes the drive from a prefix: its link, the letter blocked again as `WINE::PREFIX
  /// --create` left it (`PrefixSetup.blockLetters`), and its type.
  public func remove(from prefix: URL) throws {
    var registry = try PrefixRegistry(prefix: prefix)
    if let replaced {
      let link = linkURL(in: prefix)
      try? FileManager.default.removeItem(at: link)
      try FileManager.default.createSymbolicLink(
        atPath: link.path(percentEncoded: false), withDestinationPath: replaced)
      try WineDrive(letter: letter, link: replaced, cdrom: replacedCDROM ?? false)
        .record(in: &registry)
    } else {
      try Self.block(linkURL(in: prefix))
      try registry.removeValue(Self.drivesKey, "\(letter):")
    }
    try registry.write(to: prefix, roots: [.machine])
  }

  /// The drive, noting what its letter links to in a prefix now, unless that's blocked
  /// or itself: what its removal puts back.
  public func replacing(in prefix: URL) throws -> WineDrive {
    var drive = self
    let link = linkURL(in: prefix).path(percentEncoded: false)
    guard let left = try? FileManager.default.destinationOfSymbolicLink(atPath: link),
      left != PrefixSetup.blocked, left != self.link
    else { return drive }
    drive.replaced = left
    drive.replacedCDROM =
      try PrefixRegistry(prefix: prefix).value(Self.drivesKey, "\(letter):") != nil
    return drive
  }

  /// A letter's link in `dosdevices` made blocked again, whatever was there.
  public static func block(_ link: URL) throws {
    try? FileManager.default.removeItem(at: link)
    try FileManager.default.createSymbolicLink(
      atPath: link.path(percentEncoded: false), withDestinationPath: PrefixSetup.blocked)
  }

  /// Its type: the value `<letter>:`, `cdrom`, for a CD-ROM, which a drive without it
  /// doesn't have.
  public func record(in registry: inout PrefixRegistry) throws {
    if cdrom {
      try registry.set(Self.drivesKey, "\(letter):", .string("cdrom"))
    } else {
      try registry.removeValue(Self.drivesKey, "\(letter):")
    }
  }

  /// Writes the label and serial at the drive's folder's root, those given: the label as
  /// given, the serial as eight upper-case hex digits, each with no line break.
  public func writeLabelAndSerial(in folder: URL) throws {
    if let label {
      try Data(label.utf8).write(to: folder.appending(path: ".windows-label"))
    }
    if let serial {
      try Data(try Self.serial(serial).utf8).write(
        to: folder.appending(path: ".windows-serial"))
    }
  }

  /// A serial as Wine reads it: eight upper-case hex digits.
  public static func serial(_ text: String) throws -> String {
    var digits = text.uppercased()
    if digits.hasPrefix("0X") { digits.removeFirst(2) }
    guard !digits.isEmpty, digits.count <= 8, digits.allSatisfy(\.isHexDigit) else {
      throw WineError("--serial=\(text) isn't a serial: it's up to eight hex digits")
    }
    return String(repeating: "0", count: 8 - digits.count) + digits
  }

  /// The relative path from one folder to another, both absolute.
  public static func relativePath(from folder: URL, to target: URL) -> String {
    let from = MacPath.normalized(folder).pathComponents.filter { $0 != "/" }
    let to = MacPath.normalized(target).pathComponents.filter { $0 != "/" }
    var shared = 0
    while shared < from.count && shared < to.count && from[shared] == to[shared] {
      shared += 1
    }
    let parts = Array(repeating: "..", count: from.count - shared) + to[shared...]
    return parts.isEmpty ? "." : parts.joined(separator: "/")
  }
}
