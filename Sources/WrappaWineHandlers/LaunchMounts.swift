import Foundation
import WineKit
import WrappaExtensionKit

/// The module's mount types at launch: each placed in Wine's session, which it holds open
/// until it's removed (docs/modules/wine.md § "At launch").
enum LaunchMounts {
  /// Fails the step while any of Wine's processes runs: placing or removing a mount that
  /// writes the registry is done only while nothing of Wine's is alive.
  static func refuseWhileWineRuns(
    _ session: WineLaunchSession, _ what: String, _ step: any StepContext
  ) throws {
    let running = WineProcesses(session.installation).list()
    guard running.isEmpty else {
      throw step.refuse(
        "\(what) changes the prefix's registry, so it's done only while none of Wine's "
          + "processes runs, and these are: "
          + Set(running.map(\.name)).sorted().joined(separator: ", "))
    }
  }
}

extension LinkMount {
  var holder: String { "mount link \(shortHash(source + "\n" + target))" }

  /// docs/modules/wine.md § "Links" - exactly, at launch: from a store's folder (any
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
      do {
        try session.place(
          try WineLink(
            source: linked, windowsTarget: target, prefix: session.place.prefix,
            setAside: session.setAside(named: "link-\(shortHash(source + "\n" + target))"),
            seeds: store != nil, collects: store != nil))
      } catch let error as WineError {
        throw step.refuse(error.message)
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
      do {
        let link = try WineLink(
          source: session.temp, windowsTarget: target, prefix: session.place.prefix,
          setAside: session.temp)
        try session.removeLink(link.target)
      } catch let error as WineError {
        throw step.refuse(error.message)
      }
      try await WineLaunch.release(holder, session, step)
    }
  }
}

extension RegistryMount {
  var holder: String { "mount registry \(shortHash(source))" }

  /// docs/modules/wine.md § "Registry layers" - at launch: placing one splits what's
  /// composed, then composes them all, `identity.reg` first, with Wine running failing
  /// the step.
  func placeAtLaunch(_ step: any StepContext, layer: RegistryLayer) async throws {
    try await WineLaunch.declareNeeds(step)
    let (source, holder) = (source, holder)
    try await step.work("compose the registry layer \(source)") {
      let session = try await WineLaunch.hold(holder, step)
      try LaunchMounts.refuseWhileWineRuns(session, "placing a wine::registry mount", step)
      let core = step as? any CoreModuleStepContext
      try session.recompose(log: { core?.log($0) }, change: { $0.append(layer) })
    }
  }

  /// Removed: split, then the rest composed again, and the session let go.
  func removeAtLaunch(_ step: any StepContext, file: URL) async throws {
    try await WineLaunch.declareNeeds(step)
    let (source, holder) = (source, holder)
    try await step.work("split the registry layer \(source)") {
      let session = try await WineLaunch.session(step)
      if await WineLaunchSessions.shared.isOpen(session) {
        try LaunchMounts.refuseWhileWineRuns(session, "removing a wine::registry mount", step)
        let core = step as? any CoreModuleStepContext
        let removed = file.standardizedFileURL
        try session.recompose(
          log: { core?.log($0) },
          change: { layers in
            layers.removeAll { $0.file.standardizedFileURL == removed }
          })
      }
      try await WineLaunch.release(holder, session, step)
    }
  }
}

extension DriveMount {
  var holder: String { "mount drive \(letter.lowercased())" }

  /// docs/modules/wine.md § "A drive for some steps" - at launch: one `source` or `path`,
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
      do {
        try drive.place(
          in: session, store: try await drive.storeFolder(step), contents: try step.tree())
      } catch let error as WineError {
        throw step.refuse(error.message)
      }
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
        try LaunchMounts.refuseWhileWineRuns(session, "removing a wine::drive mount", step)
        do {
          try session.removeDrive(letter)
        } catch let error as WineError {
          throw step.refuse(error.message)
        }
      }
      try await WineLaunch.release(holder, session, step)
    }
  }
}
