import CryptoKit
import Foundation
import WineKit
import WrappaExtensionKit

/// The mount type `wine::drive` at build: a drive for as long as the mount lasts, its
/// sources merged into one folder, the first given winning
/// (docs/modules/wine.md § "A drive for some steps").
struct DriveMount: WrappaMountType {
  static let name = "drive"
  static let usableIn: Set<Use> = [.build]

  @Option(name: "letter") var letter: String
  @Option(name: "source", repeating: .text(.hostRelativePath)) var source: [String]
  @Option(name: "path", kind: .text(.wrappRelativePath)) var path: String?
  @Option(name: "cdrom") var cdrom = false
  @Option(name: "label") var label: String?
  @Option(name: "serial") var serial: String?
  @Option(name: "seed") var seed: String?

  /// Where the drives' folders are made, from `Contents/`.
  static let drivesFolder = "SharedSupport/.wine-drives"

  var writes: [String] {
    let letter = letter.lowercased()
    var writes = ["\(WineScheme.prefixFolder)dosdevices/\(letter):"]
    if path == nil { writes.append("\(Self.drivesFolder)/\(letter)") }
    return writes
  }

  func place(_ step: any StepContext) async throws {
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
    let letter = letter.lowercased()
    let merged = path == nil
    try await step.work("remove drive \(letter.uppercased()):") {
      let tree = try step.tree()
      let prefix = tree.appending(
        path: "SharedSupport/\(PrefixImage.folderName)", directoryHint: .isDirectory)
      try WineDrive(letter: letter, link: "").remove(from: prefix)
      if merged {
        try? FileManager.default.removeItem(
          at: tree.appending(path: "\(Self.drivesFolder)/\(letter)"))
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
