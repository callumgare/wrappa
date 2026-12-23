import Foundation
import WineKit
import WrappaExtensionKit

/// The module's mount types at launch: each placed in Wine's session, which it holds open
/// until it's removed (docs/modules/wine/prefix.md § "At launch").
enum LaunchMounts {
  /// Fails the step while any of Wine's processes runs: placing or removing a mount that
  /// writes the registry is done only while nothing of Wine's is alive.
  static func refuseWhileWineRuns(
    _ session: WineLaunchSession, _ what: String, _ step: any StepContext
  ) async throws {
    try await refusing(step) { try session.refuseWhileWineRuns(what) }
  }

  /// Runs `body` on a thread of its own, as the session's work waits on its lock, on
  /// files and on programs, a `WineError` failing the step with its message.
  @discardableResult
  static func refusing<T: Sendable>(
    _ step: any StepContext, _ body: @escaping @Sendable () throws -> T
  ) async throws -> T {
    do {
      return try await offThePool(body)
    } catch let error as WineError {
      throw step.refuse(error.message)
    }
  }
}

extension LinkMount {
  var holder: String { "mount link \(shortHash(source + "\n" + target))" }

  /// docs/modules/wine/drives-and-links.md § "Links" - exactly, at launch: from a store's folder (any
  /// store) or a folder in the app, placed through the session's record.
  func placeAtLaunch(
    _ step: any StepContext, store: (root: String, inside: String)?, storeFolder: URL?
  ) async throws {
    try await WineLaunch.declareNeeds(step)
    let (source, target, holder) = (source, target, holder)
    try await step.work("link \(target)") {
      let session = try await WineLaunch.hold(holder, step)
      let linked: URL =
        if let storeFolder, let store {
          store.inside.isEmpty
            ? storeFolder : storeFolder.appending(path: store.inside, directoryHint: .isDirectory)
        } else {
          try step.tree().appending(path: source, directoryHint: .isDirectory)
        }
      try await LaunchMounts.refusing(step) {
        try session.placeLink(from: linked, to: target, fromStore: store != nil)
      }
    }
  }

  /// Removed: what a program wrote collected, the link removed, what it set aside put
  /// back, and the session let go.
  func removeAtLaunch(_ step: any StepContext) async throws {
    try await WineLaunch.declareNeeds(step)
    let (target, holder) = (target, holder)
    try await step.work("unlink \(target)") {
      let session = try await WineLaunch.session(step)
      try await LaunchMounts.refusing(step) { try session.removeLink(at: target) }
      try await WineLaunch.release(holder, session, step)
    }
  }
}

extension RegistryMount {
  var holder: String { "mount registry \(shortHash(source))" }

  /// docs/modules/wine/registry.md § "Registry layers" - at launch: placing one splits what's
  /// composed, then composes them all, `identity.reg` first, with Wine running failing
  /// the step.
  func placeAtLaunch(_ step: any StepContext, layer: RegistryLayer) async throws {
    try await WineLaunch.declareNeeds(step)
    let (source, holder) = (source, holder)
    try await step.work("compose the registry layer \(source)") {
      let session = try await WineLaunch.hold(holder, step)
      try await LaunchMounts.refuseWhileWineRuns(session, "placing a wine::registry mount", step)
      let core = step as? any CoreModuleStepContext
      try await LaunchMounts.refusing(step) { try session.addLayer(layer) { core?.log($0) } }
    }
  }

  /// Removed: split, then the rest composed again, and the session let go.
  func removeAtLaunch(_ step: any StepContext, file: URL) async throws {
    try await WineLaunch.declareNeeds(step)
    let (source, holder) = (source, holder)
    try await step.work("split the registry layer \(source)") {
      let session = try await WineLaunch.session(step)
      if await WineLaunchSessions.shared.isOpen(session) {
        try await LaunchMounts.refuseWhileWineRuns(session, "removing a wine::registry mount", step)
        let core = step as? any CoreModuleStepContext
        try await LaunchMounts.refusing(step) {
          try session.removeLayer(file: file) { core?.log($0) }
        }
      }
      try await WineLaunch.release(holder, session, step)
    }
  }
}

extension DriveMount {
  var holder: String { "mount drive \(letter.lowercased())" }

  /// docs/modules/wine/drives-and-links.md § "A drive for some steps" - at launch: one `source` or `path`,
  /// linked as `WINE::DRIVE` at launch links it, never at a letter the record lists.
  func placeAtLaunch(_ step: any StepContext) async throws {
    let letter = try LaunchDrive.letter(letter, step)
    guard source.isEmpty != (path == nil) else {
      throw step.refuse("a wine::drive mount takes exactly one of source and path")
    }
    guard source.count <= 1 else {
      throw step.refuse(
        "a wine::drive mount at launch takes one source, as a launch can't merge folders into "
          + "the signed app")
    }
    let named = "a wine::drive mount"
    let folder: LaunchDrive.Folder =
      if let path {
        .app(path)
      } else {
        try LaunchDrive.folder(source[0], named: named, step)
      }
    let drive = LaunchDrive(
      letter: letter, folder: folder, cdrom: cdrom, label: label,
      serial: try Drive.serial(serial, step),
      seed: try seed.map { try LaunchDrive.folder($0, named: "\(named)'s seed", step) },
      named: named)
    try drive.check(step)
    if step.phase == .plan {
      _ = try WineState.requireInstalled(step.states, for: named)
      try WineState.requireMade(step.states, for: named)
      try WineState.refuseAlive(step, "placing a wine::drive mount")
    }
    try await WineLaunch.declareNeeds(step)
    _ = try await drive.storeFolder(step)
    let holder = holder
    try await step.work("drive \(letter.uppercased()):") {
      let session = try await WineLaunch.hold(holder, step)
      try await drive.place(in: session, store: try await drive.storeFolder(step), step)
    }
  }

  /// Removed, only while none of Wine's processes runs: the letter left as the image has
  /// it, and the session let go.
  func removeAtLaunch(_ step: any StepContext) async throws {
    try await WineLaunch.declareNeeds(step)
    let (letter, holder) = (letter.lowercased(), holder)
    try await step.work("remove drive \(letter.uppercased()):") {
      let session = try await WineLaunch.session(step)
      if await WineLaunchSessions.shared.isOpen(session) {
        try await LaunchMounts.refuseWhileWineRuns(session, "removing a wine::drive mount", step)
        try await LaunchMounts.refusing(step) { try session.removeDrive(letter) }
      }
      try await WineLaunch.release(holder, session, step)
    }
  }
}
