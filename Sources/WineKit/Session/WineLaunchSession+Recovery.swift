import Foundation

/// A killed session's leftovers, recovered before the app's image is attached: always
/// against the image and shadow the killed session had, never another, as a split or a
/// collect against another image takes what's there for what Wine and its programs left.
///
/// docs/internals/wine.md § "Recovering a killed session"
extension WineLaunchSession {
  /// Steps 2 and 3: when a killed session left anything, Wine's programs it left ended;
  /// then what its record lists recovered on its own image and shadow (on its attachment
  /// if that's still attached, or attached again for it), or dropped when that image or
  /// shadow is gone or can't be attached; then whatever is at the mount point detached.
  func recoverKilled(server: WineServer, log: @Sendable (String) -> Void) async throws {
    let old = try state.read()
    let attachedNow = imaging.isAttached(at: place.prefix)
    guard attachedNow || old.attached != nil || old.hasLeftovers else { return }
    let killed = try await server.clearKilledSession()
    if !killed.isEmpty {
      log("Wine's programs a killed launch left were ended: \(killed.joined(separator: ", "))")
    }
    do {
      if old.hasLeftovers {
        try recoverLeftovers(old, attachedNow: attachedNow, log: log)
      }
    } catch {
      try? detachOld()
      throw error
    }
    try detachOld()
  }

  /// What the record lists, recovered on the image and shadow it belongs to.
  func recoverLeftovers(
    _ old: WineSession.State, attachedNow: Bool, log: @Sendable (String) -> Void
  ) throws {
    if attachedNow, old.attached != nil {
      try recoverRecord(log: log)
      return
    }
    guard let recorded = old.attached ?? old.leftOn else {
      return drop(because: "the image it was on isn't recorded", log: log)
    }
    if let gone = Self.whyUnattachable(recorded) {
      return drop(because: gone, log: log)
    }
    if attachedNow { try detachOld() }
    do {
      try state.attach(
        URL(fileURLWithPath: recorded.image),
        shadow: recorded.shadow.map { URL(fileURLWithPath: $0) },
        at: place.prefix, imaging: imaging)
    } catch {
      return drop(because: "its image couldn't be attached again (\(error))", log: log)
    }
    try recoverRecord(log: log)
  }

  /// Why a killed session's image and shadow can't be attached again for its recovery:
  /// the image gone or replaced by another (its record beside it names another shadow),
  /// or the shadow gone. Nil when they can be.
  static func whyUnattachable(_ attachment: WineSession.State.Attachment) -> String? {
    let manager = FileManager.default
    let image = URL(fileURLWithPath: attachment.image)
    guard manager.fileExists(atPath: image.path(percentEncoded: false)) else {
      return "the image it was on, \(attachment.image), is gone"
    }
    guard let shadowPath = attachment.shadow else { return nil }
    let shadow = URL(fileURLWithPath: shadowPath)
    let recordFile = image.deletingLastPathComponent().appending(path: PrefixRecord.fileName)
    guard let record = try? PrefixRecord.read(from: recordFile),
      record.shadowName == shadow.lastPathComponent
    else {
      return "the image it was on, \(attachment.image), has been replaced by another"
    }
    guard manager.fileExists(atPath: shadow.path(percentEncoded: false)) else {
      return "its shadow, \(shadowPath), is gone"
    }
    return nil
  }

  /// Recovers what the record lists on the image attached now; one that fails is tried
  /// once more, then what's still left is dropped, logging so, its files left where they
  /// are, rather than failing every launch after.
  func recoverRecord(log: @Sendable (String) -> Void) throws {
    let wine = WineProcesses(installation)
    var failure: (any Error)?
    for _ in 0..<2 {
      do {
        let collected = try state.recover(prefix: place.prefix, wine: wine)
        if !collected.isEmpty {
          log("a killed launch's files were collected: \(collected.joined(separator: ", "))")
        }
        return
      } catch {
        // Wine running isn't something a retry or a drop mends.
        guard wine.list().isEmpty else { throw error }
        failure = error
      }
    }
    drop(because: "its recovery failed twice (\(failure.map { "\($0)" } ?? "?"))", log: log)
  }

  /// Drops what the record lists without recovering it: the registry's composition with
  /// no split, the links and drives with nothing collected or moved, so their files stay
  /// where they are; logged, naming what was dropped.
  func drop(because reason: String, log: @Sendable (String) -> Void) {
    let dropped = try? state.update { state -> [String] in
      var dropped: [String] = []
      if state.registry != nil { dropped.append("the registry's layers' changes") }
      dropped += state.links.map { link in
        switch link.target {
        case .folder(let path): "the link at \(path)"
        case .files(let folder, let pattern): "the link at \(folder)/\(pattern)"
        }
      }
      dropped += state.drives.map { "the drive \($0.letter.uppercased()):" }
      state.registry = nil
      state.registrySaved = [:]
      state.links = []
      state.drives = []
      return dropped
    }
    // What the links set aside was the old image's.
    try? FileManager.default.removeItem(at: setAside)
    log(
      "a killed launch's session can't be recovered, as \(reason), so what it left is "
        + "dropped: \((dropped ?? []).joined(separator: ", "))")
  }

  /// Detaches whatever is at the mount point, and the image the record says is attached,
  /// or fails.
  func detachOld() throws {
    let old = try state.read().attached
    let detached = try imaging.detach(
      place.prefix, image: old.map { URL(fileURLWithPath: $0.image) })
    guard detached else {
      throw WineError(
        "the prefix a killed launch left attached at \(place.prefix.path(percentEncoded: false)) couldn't be detached"
      )
    }
    try state.update { state in
      if state.hasLeftovers, let attached = state.attached { state.leftOn = attached }
      state.attached = nil
    }
  }
}
