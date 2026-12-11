import Foundation
import WineKit
import WrappaExtensionKit

/// A drive at launch, `WINE::DRIVE`'s or a `wine::drive` mount's, as a Wrappfile writes it:
/// its folder read by its form, then placed by `WineKit`'s `WineLaunchDrive`, as a caller's
/// own launcher places one (docs/modules/wine.md § "Drives" - exactly, at launch).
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
    do {
      return try WineLaunchDrive.letter(text)
    } catch let error as WineError {
      throw step.refuse(error.message)
    }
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

  /// What the plan checks, as `WineKit` checks it: `--seed` only for a store, from the app
  /// or the image; `--label` and `--serial` only into a store.
  func check(_ step: any StepContext) throws {
    _ = try kit(store: URL(fileURLWithPath: "/"), step)
  }

  /// The drive as `WineKit` places it, its store's folder given.
  func kit(store: URL?, _ step: any StepContext) throws -> WineLaunchDrive {
    func kitFolder(_ folder: Folder) throws -> WineLaunchDrive.Folder {
      switch folder {
      case .image(let path): return .image(path)
      case .mac(let path): return .mac(path)
      case .app(let path): return .app(path)
      case .store:
        guard let store else { throw WineError("\(named)'s store wasn't given") }
        return .store(store)
      }
    }
    do {
      return try WineLaunchDrive(
        letter: letter, folder: try kitFolder(folder), cdrom: cdrom, label: label,
        serial: serial, seed: try seed.map(kitFolder), named: named)
    } catch let error as WineError {
      throw step.refuse(error.message)
    }
  }

  /// The store's folder it's linked to, declared when planned, granted at work.
  func storeFolder(_ step: any StepContext) async throws -> URL? {
    guard case .store(let root, let inside) = folder else { return nil }
    let base = try await step.store(root, write: true, rebuildOnContentsChange: false)
    return inside.isEmpty ? base : base.appending(path: inside, directoryHint: .isDirectory)
  }

  /// Places it in the open session, as `WineLaunchDrive.place(in:)` does.
  func place(in session: WineLaunchSession, store: URL?, _ step: any StepContext) throws {
    let drive = try kit(store: store, step)
    do {
      try drive.place(in: session)
    } catch let error as WineError {
      throw step.refuse(error.message)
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
      try drive.place(in: session, store: try await drive.storeFolder(step), step)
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
