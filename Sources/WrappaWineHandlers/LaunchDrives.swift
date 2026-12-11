import Foundation
import WineKit
import WrappaExtensionKit

/// A drive at launch, `WINE::DRIVE`'s or a `wine::drive` mount's: its folder read by its
/// form, linked from the attached image, and kept in the session's record
/// (docs/modules/wine.md § "Drives" - exactly, at launch).
struct LaunchDrive: Sendable {
  /// Where its folder is, by its form.
  enum Folder: Sendable, Equatable {
    /// A Windows path on `C:`, in the attached image: its path from `C:\`.
    case image(String)
    /// A path of the Mac's.
    case mac(String)
    /// A store's folder, `store://<name>`, and the path in it.
    case store(root: String, inside: String)
    /// A path in the app, from `Contents/`.
    case app(String)
  }

  var letter: String
  var folder: Folder
  var cdrom: Bool
  var label: String?
  var serial: String?
  /// `--seed`'s folder: in the app, or a Windows path in the image.
  var seed: Folder?
  /// What it's called in a failure: `WINE::DRIVE` or `a wine::drive mount`.
  var named: String

  /// A letter at launch: `a`, `b`, or `d` to `y`, lower-case.
  static func letter(_ text: String, _ step: any StepContext) throws -> String {
    let lower = text.lowercased()
    guard lower.count == 1, let character = lower.first,
      character == "a" || character == "b" || ("d"..."y").contains(character)
    else {
      throw step.refuse(
        "\(text) isn't a drive's letter at launch: it's A, B, or one of D to Y, as C: is the "
          + "prefix's and Z: is blocked")
    }
    return lower
  }

  /// A folder by its form.
  static func folder(_ text: String, named: String, _ step: any StepContext) throws -> Folder {
    var path = text
    if path.lowercased().hasPrefix("wine://") { path = String(path.dropFirst("wine://".count)) }
    let windows: WindowsPath?
    do { windows = try WindowsPath.read(path) } catch let error as WineError {
      throw step.refuse("\(named)'s folder: \(error.message)")
    }
    if let windows {
      guard windows.letter == "c" else {
        throw step.refuse("\(named)'s folder \(text) is on another drive: it's a folder on C:")
      }
      return .image(windows.relative)
    }
    if path.hasPrefix("store://") {
      let rest = path.dropFirst("store://".count)
      let parts = rest.split(separator: "/", maxSplits: 1).map(String.init)
      guard let name = parts.first, !name.isEmpty else {
        throw step.refuse("\(named)'s folder \(text) names no store")
      }
      return .store(root: "store://\(name)", inside: parts.count > 1 ? parts[1] : "")
    }
    if path.contains("://") {
      throw step.refuse(
        "\(named)'s folder \(text) is a scheme's path: at launch it's a store's folder, a "
          + "Windows path on C:, a path of the Mac's or a folder in the app")
    }
    if path.hasPrefix("/") { return .mac(path) }
    while path.hasPrefix("./") { path.removeFirst(2) }
    while path.hasSuffix("/") { path.removeLast() }
    guard !path.isEmpty, !path.split(separator: "/").contains("..") else {
      throw step.refuse("\(named)'s folder \(text) isn't a folder in the app")
    }
    return .app(path)
  }

  /// What the plan checks: `--seed` only for a store, from the app or the image;
  /// `--label` and `--serial` only into a store.
  func check(_ step: any StepContext) throws {
    let isStore = if case .store = folder { true } else { false }
    if let seed {
      guard isStore else {
        throw step.refuse(
          "\(named)'s seed fills an empty store's folder, and its folder isn't a store's")
      }
      switch seed {
      case .app, .image: break
      default:
        throw step.refuse(
          "\(named)'s seed is a folder in the app or a Windows path on C:, which it fills the "
            + "store from")
      }
    }
    if !isStore, let option = label != nil ? "label" : serial != nil ? "serial" : nil {
      throw step.refuse(
        "\(named)'s \(option) is written into the drive's folder, which at launch is a "
          + "store's alone: the app is signed, the image's writes are the shadow's, and a path "
          + "of the Mac's isn't the launch's to write")
    }
  }

  /// The store's folder it's linked to, declared when planned, granted at work.
  func storeFolder(_ step: any StepContext) async throws -> URL? {
    guard case .store(let root, let inside) = folder else { return nil }
    let base = try await step.store(root, write: true, rebuildOnContentsChange: false)
    return inside.isEmpty ? base : base.appending(path: inside, directoryHint: .isDirectory)
  }

  /// Places it in the open session: only while none of Wine's processes runs, and never
  /// at a letter the record lists. The store's folder seeded and labelled first.
  func place(in session: WineLaunchSession, store: URL?, contents: URL) throws {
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
    switch folder {
    case .image(let relative):
      link = WineDrive.linkInPrefix("C:\\" + relative.replacingOccurrences(of: "/", with: "\\"))
    case .mac(let path): link = path
    case .app(let path): link = WineDrive.linkInApp(path)
    case .store:
      guard let store else { throw WineError("\(named)'s store wasn't given") }
      try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
      if let seed { try Self.seed(store, from: seed, prefix: prefix, contents: contents) }
      link = WineDrive.linkTo(store, fromPrefix: prefix)
    }
    let drive = WineDrive(
      letter: letter, link: link, cdrom: cdrom, label: label, serial: serial)
    if let store { try drive.writeLabelAndSerial(in: store) }
    try session.place(drive)
  }

  /// Fills an empty store's folder with a copy of a folder's contents.
  static func seed(_ store: URL, from seed: Folder, prefix: URL, contents: URL) throws {
    let manager = FileManager.default
    let held = (try? manager.contentsOfDirectory(atPath: store.path(percentEncoded: false))) ?? []
    guard held.filter({ $0 != ".DS_Store" }).isEmpty else { return }
    let source: URL
    switch seed {
    case .image(let relative):
      source = prefix.appending(path: "drive_c/\(relative)", directoryHint: .isDirectory)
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

extension Drive {
  /// `WINE::DRIVE` in a `LAUNCH` block: a drive for the rest of the launch, holding Wine's
  /// session open until its end (docs/modules/wine.md § "Drives" - exactly, at launch).
  func atLaunch(_ step: any StepContext) async throws {
    let letter = try LaunchDrive.letter(letter, step)
    let drive = LaunchDrive(
      letter: letter, folder: try LaunchDrive.folder(folder, named: "WINE::DRIVE", step),
      cdrom: cdrom, label: label, serial: try Self.serial(serial, step),
      seed: try seed.map { try LaunchDrive.folder($0, named: "WINE::DRIVE's seed", step) },
      named: "WINE::DRIVE")
    try drive.check(step)
    if step.phase == .plan {
      _ = try WineState.requireInstalled(step.states, for: "WINE::DRIVE")
      try WineState.requireMade(step.states, for: "WINE::DRIVE")
    }
    try await WineLaunch.declareNeeds(step)
    _ = try await drive.storeFolder(step)
    try await step.work("drive \(letter.uppercased()):") {
      let session = try await WineLaunch.hold("drive \(letter)", step)
      do {
        try drive.place(
          in: session, store: try await drive.storeFolder(step), contents: try step.tree())
      } catch let error as WineError {
        throw step.refuse(error.message)
      }
    }
  }

  /// `--serial` as Wine reads it, or the plan fails.
  static func serial(_ text: String?, _ step: any StepContext) throws -> String? {
    try text.map { text in
      do { return try WineDrive.serial(text) } catch let error as WineError {
        throw step.refuse(error.message)
      }
    }
  }
}
