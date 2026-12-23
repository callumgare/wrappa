import CryptoKit
import Foundation
import WineKit
import WrappaExtensionKit

/// The mount type `wine::drive` at build: a drive for as long as the mount lasts, its
/// sources merged into one folder, the first given winning
/// (docs/modules/wine/drives-and-links.md § "A drive for some steps").
struct DriveMount: WrappaMountType {
  static let name = "drive"
  static let usableIn: Set<Use> = [.build, .launch]

  @Option(name: "letter") var letter: String
  @Option(name: "source", repeating: .text(.hostRelativePath)) var source: [String]
  @Option(name: "path", kind: .text(.appRelativePath)) var path: String?
  @Option(name: "cdrom") var cdrom = false
  @Option(name: "label") var label: String?
  @Option(name: "serial") var serial: String?
  @Option(name: "seed") var seed: String?

  /// Where the drives' folders are made, from `Contents/`.
  static let drivesFolder = "SharedSupport/.wine-drives"

  /// The label's and serial's files it writes into a drive's folder
  /// (docs/modules/wine/drives-and-links.md § "Drives" - `--label` and `--serial`).
  var labelFiles: [String] {
    (label == nil ? [] : [".windows-label"]) + (serial == nil ? [] : [".windows-serial"])
  }

  /// Its link, and its folder under `.wine-drives`: the merged sources, or, for `path`,
  /// what the lent folder's label and serial were, set aside while it's lent.
  var writes: [String] {
    let letter = letter.lowercased()
    return ["\(WineScheme.prefixFolder)dosdevices/\(letter):", "\(Self.drivesFolder)/\(letter)"]
  }

  func place(_ step: any StepContext) async throws {
    if step.usedIn == .launch { return try await placeAtLaunch(step) }
    let letter = try Drive.letter(letter, step)
    if seed != nil {
      throw step.refuse("a wine::drive mount's seed fills a store at launch: a build has none")
    }
    guard source.isEmpty != (path == nil) else {
      throw step.refuse("a wine::drive mount takes exactly one of source and path")
    }
    let serial = try serial.map { text in
      do { return try WineDrive.serial(text) } catch let error as WineError {
        throw step.refuse(error.message)
      }
    }
    if step.phase == .plan {
      _ = try WineState.requireInstalled(step.states, for: "a wine::drive mount")
      try WineState.requireCreated(step.states, for: "a wine::drive mount")
      try WineState.refuseAlive(step, "placing a wine::drive mount")
      // docs/modules/wine/drives-and-links.md § "A drive for some steps" - exactly: never a letter the
      // prefix has already, which its removal would take with it.
      for state in [WineState.drives, WineState.macDrives]
      where step.states[state]?[letter] != nil {
        throw step.refuse(
          "a wine::drive mount on \(letter.uppercased()): can't be placed, as WINE::DRIVE "
            + "gave the prefix that letter already, and removing the mount would remove that "
            + "drive: lend it another letter")
      }
    }
    for (index, folder) in source.enumerated() {
      try await step.mount([
        "type": "bind", "source": .string(folder),
        "target": .string("\(Self.drivesFolder)/\(letter)-\(index + 1)"),
      ])
    }
    let (sources, path, cdrom, label) = (source.count, path, cdrom, label)
    try await step.work("drive \(letter.uppercased()):") {
      let tree = try step.tree()
      let prefix = tree.appending(
        path: "SharedSupport/\(PrefixImage.folderName)", directoryHint: .isDirectory)
      let inApp = path ?? "\(Self.drivesFolder)/\(letter)"
      let folder = tree.appending(path: inApp, directoryHint: .isDirectory)
      if path != nil {
        // What the lent folder had is set aside, and put back when it's removed.
        try Self.setAside(
          labelFiles, of: folder, into: tree.appending(path: Self.aside(letter)))
      }
      if path == nil {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 1...sources {
          try Self.merge(
            tree.appending(path: "\(Self.drivesFolder)/\(letter)-\(index)"), into: folder)
        }
      }
      let link =
        inApp.hasPrefix(WineScheme.prefixFolder)
        ? Drive.linkInPrefix(inApp) : WineDrive.linkInApp(inApp)
      let drive = WineDrive(
        letter: letter, link: link, cdrom: cdrom, label: label, serial: serial)
      try drive.writeLabelAndSerial(in: folder)
      try drive.place(in: prefix)
    }
  }

  func remove(_ step: any StepContext) async throws {
    // docs/extensions/protocol/actions.md § "Mount types" - described again where it's
    // removed, with what's alive there.
    try WineState.refuseAlive(step, "removing a wine::drive mount")
    if step.usedIn == .launch { return try await removeAtLaunch(step) }
    let letter = letter.lowercased()
    let (path, labelFiles) = (path, labelFiles)
    try await step.work("remove drive \(letter.uppercased()):") {
      let tree = try step.tree()
      let prefix = tree.appending(
        path: "SharedSupport/\(PrefixImage.folderName)", directoryHint: .isDirectory)
      try WineDrive(letter: letter, link: "").remove(from: prefix)
      // A lent folder loses the label and serial it was given, and gets back its own.
      if let path {
        try Self.putBack(
          labelFiles, of: tree.appending(path: path, directoryHint: .isDirectory),
          from: tree.appending(path: Self.aside(letter)))
      }
      try? FileManager.default.removeItem(
        at: tree.appending(path: "\(Self.drivesFolder)/\(letter)"))
      let drives = tree.appending(path: Self.drivesFolder, directoryHint: .isDirectory)
      if (try? FileManager.default.contentsOfDirectory(atPath: drives.path))?.isEmpty == true {
        try? FileManager.default.removeItem(at: drives)
      }
    }
  }

  /// Where a lent folder's own label and serial are set aside, from `Contents/`.
  static func aside(_ letter: String) -> String { "\(drivesFolder)/\(letter)/lent-labels" }

  /// Moves a folder's label or serial files aside, so the mount's own can be written.
  static func setAside(_ names: [String], of folder: URL, into aside: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: aside, withIntermediateDirectories: true)
    for name in names {
      let file = folder.appending(path: name)
      guard manager.fileExists(atPath: file.path(percentEncoded: false)) else { continue }
      try manager.moveItem(at: file, to: aside.appending(path: name))
    }
  }

  /// Removes the label or serial files the mount wrote, and puts back what was aside.
  static func putBack(_ names: [String], of folder: URL, from aside: URL) throws {
    let manager = FileManager.default
    for name in names {
      let file = folder.appending(path: name)
      try? manager.removeItem(at: file)
      let kept = aside.appending(path: name)
      if manager.fileExists(atPath: kept.path(percentEncoded: false)) {
        try manager.moveItem(at: kept, to: file)
      }
    }
  }

  /// Merges a folder into another, cloning what isn't there: what's there already wins.
  static func merge(_ from: URL, into: URL) throws {
    let manager = FileManager.default
    for name in try manager.contentsOfDirectory(atPath: from.path(percentEncoded: false)) {
      let source = from.appending(path: name)
      let destination = into.appending(path: name)
      var isFolder: ObjCBool = false
      if !manager.fileExists(
        atPath: destination.path(percentEncoded: false), isDirectory: &isFolder)
      {
        try manager.copyItem(at: source, to: destination)
      } else if isFolder.boolValue, wineIsFolder(source) {
        try merge(source, into: destination)
      }
    }
  }
}

/// Whether a path is a folder, following a link.
func wineIsFolder(_ url: URL) -> Bool {
  var folder: ObjCBool = false
  return FileManager.default.fileExists(
    atPath: url.path(percentEncoded: false), isDirectory: &folder) && folder.boolValue
}

/// The first 16 hex digits of the SHA-256 of some text: a mount's own folder's name.
func shortHash(_ text: String) -> String {
  SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
}
