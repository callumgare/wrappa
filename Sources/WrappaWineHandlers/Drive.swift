import Foundation
import WineKit
import WrappaExtensionKit

/// `WINE::DRIVE <letter> <folder> [--cdrom] [--seed] [--label] [--serial]` at build: the
/// drive's link and registry type, kept in the prefix, and the `drives` state
/// (docs/modules/wine/drives-and-links.md § "Drives").
struct Drive: WrappaInstruction {
  static let keyword = "DRIVE"
  static let usableIn: Set<Use> = [.build, .launch]

  @Argument(name: "letter") var letter: String
  @Argument(name: "folder") var folder: String
  @Option(name: "cdrom") var cdrom = false
  @Option(name: "seed") var seed: String?
  @Option(name: "label") var label: String?
  @Option(name: "serial") var serial: String?

  /// Where a drive's folder is, by its form.
  enum Place: Equatable {
    /// In the app, by its path from `Contents/` (in the prefix too).
    case app(String, inPrefix: Bool)
    /// A path of the Mac's.
    case mac(String)
  }

  func body(_ step: any StepContext) async throws {
    if step.usedIn == .launch { return try await atLaunch(step) }
    let letter = try Self.letter(letter, step)
    if seed != nil {
      throw step.refuse(
        "WINE::DRIVE --seed fills a store at launch, and a build has none to fill: use it in "
          + "a LAUNCH block")
    }
    let place = try Self.place(folder, step)
    let serial = try serial.map { text in
      do { return try WineDrive.serial(text) } catch let error as WineError {
        throw step.refuse(error.message)
      }
    }
    if case .mac(let path) = place,
      let option = label != nil ? "label" : serial != nil ? "serial" : nil
    {
      throw step.refuse(
        "WINE::DRIVE --\(option) writes into the drive's folder, and \(path) is a path of the "
          + "Mac's, which a build can't write: give the folder its .windows-\(option) itself")
    }
    if step.phase == .plan {
      _ = try WineState.requireInstalled(step.states, for: "WINE::DRIVE")
      try WineState.requireCreated(step.states, for: "WINE::DRIVE")
      try WineState.refuseAlive(step, "WINE::DRIVE")
      var drives = step.states[WineState.drives]?.objectValue ?? [:]
      var macDrives = step.states[WineState.macDrives]?.objectValue ?? [:]
      switch place {
      case .app(let path, _):
        drives[letter] = .string(path)
        macDrives[letter] = nil
      case .mac(let path):
        drives[letter] = .string(path)
        macDrives[letter] = [
          "letter": .string(letter), "path": .string(path), "cdrom": .bool(cdrom),
        ]
      }
      try await step.set(WineState.drives, to: .object(drives))
      try await step.set(WineState.macDrives, to: .object(macDrives))
    }
    let (cdrom, label) = (cdrom, label)
    try await step.work("drive \(letter.uppercased()):") {
      let tree = try step.tree()
      let prefix = tree.appending(
        path: "SharedSupport/\(PrefixImage.folderName)", directoryHint: .isDirectory)
      switch place {
      case .app(let path, let inPrefix):
        let drive = WineDrive(
          letter: letter,
          link: inPrefix ? Self.linkInPrefix(path) : WineDrive.linkInApp(path), cdrom: cdrom,
          label: label, serial: serial)
        let folder = tree.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try drive.writeLabelAndSerial(in: folder)
        try drive.place(in: prefix)
      case .mac(let path):
        // Its link is made as each session opens; its type is the prefix's from now on.
        var registry = try PrefixRegistry(prefix: prefix)
        try WineDrive(letter: letter, link: path, cdrom: cdrom).record(in: &registry)
        try registry.write(to: prefix, roots: [.machine])
      }
    }
  }

  /// A letter from `d` to `y`, lower-case.
  static func letter(_ text: String, _ step: any StepContext) throws -> String {
    let lower = text.lowercased()
    guard lower.count == 1, let character = lower.first, ("d"..."y").contains(character) else {
      throw step.refuse(
        "\(text) isn't a drive's letter: it's one of D to Y, as C: is the prefix's and Z: "
          + "is blocked")
    }
    return lower
  }

  /// A drive's folder by its form: a Windows path in the prefix, a path of the Mac's, or
  /// a path in the app (docs/modules/wine/drives-and-links.md § "Drives" - exactly, at build).
  static func place(_ folder: String, _ step: any StepContext) throws -> Place {
    var text = folder
    if text.lowercased().hasPrefix("wine://") { text = String(text.dropFirst("wine://".count)) }
    // docs/modules/wine/drives-and-links.md § "Windows paths" - exactly: never out of the prefix.
    let windows: WindowsPath?
    do { windows = try WindowsPath.read(text) } catch let error as WineError {
      throw step.refuse("WINE::DRIVE's folder: \(error.message)")
    }
    if let windows {
      guard windows.letter == "c" else {
        throw step.refuse(
          "WINE::DRIVE's folder \(folder) is on another drive: a folder in the prefix is "
            + "written on C:")
      }
      let rest = windows.relative
      return .app(
        WineScheme.prefixFolder + "drive_c" + (rest.isEmpty ? "" : "/" + rest), inPrefix: true)
    }
    if text.contains("://") {
      throw step.refuse(
        "WINE::DRIVE's folder \(folder) is a scheme's path: a store as a drive is a launch's, "
          + "written in a LAUNCH block, as a build never reaches one as a drive")
    }
    if text.hasPrefix("/") { return .mac(text) }
    var path = text
    while path.hasPrefix("./") { path.removeFirst(2) }
    while path.hasSuffix("/") { path.removeLast() }
    guard !path.isEmpty, !path.split(separator: "/").contains("..") else {
      throw step.refuse("WINE::DRIVE's folder \(folder) isn't a folder in the app")
    }
    return .app(path, inPrefix: path.hasPrefix(WineScheme.prefixFolder))
  }

  /// The link from `dosdevices` to a folder in the prefix, by its path from `Contents/`.
  static func linkInPrefix(_ path: String) -> String {
    let inside = path.dropFirst(WineScheme.prefixFolder.count)
    return "../" + inside
  }
}
