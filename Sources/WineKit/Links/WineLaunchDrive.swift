import Foundation

/// A drive for the rest of a launch, `WINE::DRIVE`'s launch form as a call: its folder by
/// its form, linked from the attached image and kept in the session's record, so it's
/// removed at the session's close.
///
/// ```swift
/// let saves = WineLaunchDrive(
///   letter: "a", folder: .store(savesStore), seed: .image(#"Game\Saves"#), label: "SAVES")
/// try saves.place(in: session)
/// ```
///
/// docs/modules/wine/drives-and-links.md § "Drives" - exactly, at launch
public struct WineLaunchDrive: Sendable, Equatable {
  /// Where its folder is, by its form.
  public enum Folder: Sendable, Equatable {
    /// A folder on `C:`, in the attached image: its path from `C:\`, `\` or `/` between
    /// its parts (`Game\Discs\1`), or the whole Windows path (`C:\Game\Discs\1`). A
    /// `..` that climbs above `C:\`, and another drive's letter, are refused.
    case image(String)
    /// A path of the Mac's, absolute; one that isn't is refused.
    case mac(String)
    /// A store's folder, which the caller gives.
    case store(URL)
    /// A folder in the app, by its path from `Contents/`; one whose `..` leaves the app is
    /// refused.
    case app(String)
  }

  /// Its letter at launch, lower-case: `a`, `b`, or `d` to `y`.
  public var letter: String
  /// The folder it is.
  public var folder: Folder
  /// Whether Wine sees it as a CD-ROM.
  public var cdrom: Bool
  /// Its label, written into a store's folder.
  public var label: String?
  /// Its serial, eight hex digits, written into a store's folder.
  public var serial: String?
  /// What fills an empty store's folder: a folder in the app, or one on `C:` in the image.
  public var seed: Folder?
  /// What it's called in a failure.
  public var named: String

  /// A drive, its letter checked (``letter(_:)``) and the rest by ``check()``.
  public init(
    letter: String, folder: Folder, cdrom: Bool = false, label: String? = nil,
    serial: String? = nil, seed: Folder? = nil, named: String = "WINE::DRIVE"
  ) throws {
    self.letter = try Self.letter(letter)
    self.folder = folder
    self.cdrom = cdrom
    self.label = label
    self.serial = try serial.map(WineDrive.serial)
    self.seed = seed
    self.named = named
    try check()
  }

  /// A letter at launch: `a`, `b`, or `d` to `y`, lower-cased; anything else is refused.
  public static func letter(_ text: String) throws -> String {
    let lower = text.lowercased()
    guard lower.count == 1, let character = lower.first,
      character == "a" || character == "b" || ("d"..."y").contains(character)
    else {
      throw WineError(
        "\(text) isn't a drive's letter at launch: it's A, B, or one of D to Y, as C: is the "
          + "prefix's and Z: is blocked")
    }
    return lower
  }

  /// Refuses what `WINE::DRIVE` in a `LAUNCH` refuses: a folder on `C:` whose `..` climbs
  /// above its root, or on another drive; a path of the Mac's that isn't absolute; a
  /// folder in the app whose `..` leaves it, or that's the app's `Contents/` itself; a seed
  /// for a folder that isn't a store's, or that comes from anywhere but the app or the
  /// image; and a label or serial for one that isn't a store's: the app is signed, the
  /// image's writes are the shadow's, and a path of the Mac's isn't the launch's to write.
  public func check() throws {
    _ = try Self.resolved(folder, as: "\(named)'s folder")
    if let seed { _ = try Self.resolved(seed, as: "\(named)'s seed") }
    let isStore = if case .store = folder { true } else { false }
    if let seed {
      guard isStore else {
        throw WineError(
          "\(named)'s seed fills an empty store's folder, and its folder isn't a store's")
      }
      switch seed {
      case .app, .image: break
      default:
        throw WineError(
          "\(named)'s seed is a folder in the app or a Windows path on C:, which it fills the "
            + "store from")
      }
    }
    if !isStore, let option = label != nil ? "label" : serial != nil ? "serial" : nil {
      throw WineError(
        "\(named)'s \(option) is written into the drive's folder, which at launch is a "
          + "store's alone: the app is signed, the image's writes are the shadow's, and a path "
          + "of the Mac's isn't the launch's to write")
    }
  }

  /// Places it in the open session: only while none of Wine's processes runs, and never
  /// at a letter the prefix's record lists, nor one the session holds already. A store's
  /// folder is made, seeded when empty, and given its label and serial first.
  public func place(in session: WineLaunchSession) throws {
    try check()
    guard WineProcesses(session.installation).list().isEmpty else {
      throw WineError(
        "\(named) on \(letter.uppercased()): writes the registry, so it's placed only while "
          + "none of Wine's processes runs, and Wine is running")
    }
    guard !session.record.drives.contains(where: { $0.letter == letter }) else {
      throw WineError(
        "\(named) on \(letter.uppercased()): can't be placed, as the prefix's record lists "
          + "that letter as a drive at a path of the Mac's")
    }
    let prefix = session.place.prefix
    let link: String
    var store: URL?
    switch try Self.resolved(folder, as: "\(named)'s folder") {
    case .image(let relative):
      link = WineDrive.linkInPrefix("C:\\" + relative.replacingOccurrences(of: "/", with: "\\"))
    case .mac(let path): link = path
    case .app(let path): link = WineDrive.linkInApp(path)
    case .store(let folder):
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      if let seed {
        try Self.seed(
          folder, from: try Self.resolved(seed, as: "\(named)'s seed"), prefix: prefix,
          contents: session.contents)
      }
      link = WineDrive.linkTo(folder, fromPrefix: prefix)
      store = folder
    }
    let drive = WineDrive(letter: letter, link: link, cdrom: cdrom, label: label, serial: serial)
    if let store { try drive.writeLabelAndSerial(in: store) }
    try session.place(drive)
  }

  /// Removes it from the session, only while none of Wine's processes runs: its letter left
  /// as the image has it.
  public func remove(from session: WineLaunchSession) throws {
    try session.refuseWhileWineRuns("removing \(named) on \(letter.uppercased()):")
    try session.removeDrive(letter)
  }

  /// A folder with its path worked out: one on `C:` as its path below `C:\`, `/` between
  /// its parts; one in the app as its path from `Contents/`, `.` and `..` worked out.
  /// What leaves the image's `C:` or the app, and a path of the Mac's that isn't
  /// absolute, are refused, naming `what`.
  static func resolved(_ folder: Folder, as what: String) throws -> Folder {
    switch folder {
    case .image(let path):
      let read: WindowsPath
      do {
        if let whole = try WindowsPath.read(path) {
          guard whole.letter == "c" else {
            throw WineError(
              "\(what) \(path) is on another drive: it's a folder on C:, in the attached image")
          }
          read = whole
        } else {
          read = try WindowsPath.read("C:\\" + path) ?? WindowsPath(letter: "c", segments: [])
        }
      } catch let error as WineError {
        throw WineError("\(what): \(error.message)")
      }
      return .image(read.relative)
    case .mac(let path):
      guard path.hasPrefix("/") else {
        throw WineError("\(what) \(path) isn't an absolute path, as a path of the Mac's is")
      }
      return folder
    case .app(let path):
      var segments: [Substring] = []
      for part in path.split(separator: "/") {
        switch part {
        case ".": continue
        case "..":
          guard !segments.isEmpty else {
            throw WineError("\(what) \(path) isn't a folder in the app: its .. leaves the app")
          }
          segments.removeLast()
        default: segments.append(part)
        }
      }
      guard !path.hasPrefix("/"), !segments.isEmpty else {
        throw WineError("\(what) \(path) isn't a folder in the app")
      }
      return .app(segments.joined(separator: "/"))
    case .store: return folder
    }
  }

  /// Fills an empty store's folder with a copy of a folder's contents.
  static func seed(_ store: URL, from seed: Folder, prefix: URL, contents: URL) throws {
    let manager = FileManager.default
    let held = (try? manager.contentsOfDirectory(atPath: store.path(percentEncoded: false))) ?? []
    guard held.filter({ $0 != ".DS_Store" }).isEmpty else { return }
    let source: URL
    switch seed {
    case .image(let relative):
      let path = relative.replacingOccurrences(of: "\\", with: "/")
      source = prefix.appending(path: "drive_c/\(path)", directoryHint: .isDirectory)
    case .app(let path): source = contents.appending(path: path, directoryHint: .isDirectory)
    default: return
    }
    guard
      let names = try? manager.contentsOfDirectory(atPath: source.path(percentEncoded: false))
    else { return }
    for name in names {
      try manager.copyItem(at: source.appending(path: name), to: store.appending(path: name))
    }
  }
}
