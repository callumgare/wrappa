import Foundation
import Synchronization
import WrappaCoreInstructions

/// An app a build left complete and signed in its staging folder, which it owns: put in
/// place with `install(at:replacing:)`, or removed with `discard()`. One dropped without
/// either is removed in the background once it's freed; one a process that ended left is
/// removed by the next `Wrappa.init` (docs/swift-api.md § "Staging").
///
/// A build given a destination returns one already installed there.
public final class StagedApp: Sendable {
  /// The plan the app was built from.
  public let plan: Plan
  /// The build's id, which names its staging folder.
  public let buildID: String
  private let lock: StagingLock
  private let state: Mutex<State>

  enum State {
    /// In its staging folder, `app` in `folder`.
    case staged(folder: URL, app: URL)
    /// Being installed or discarded.
    case busy(folder: URL, app: URL)
    case installed(URL)
    case discarded
  }

  init(plan: Plan, buildID: String, lock: StagingLock, folder: URL, app: URL) {
    self.plan = plan
    self.buildID = buildID
    self.lock = lock
    self.state = Mutex(.staged(folder: folder, app: app))
  }

  /// Where the app is: in staging, or where it was installed; nil once discarded.
  public var url: URL? {
    state.withLock { state in
      switch state {
      case .staged(_, let app), .busy(_, let app): app
      case .installed(let url): url
      case .discarded: nil
      }
    }
  }

  /// Whether it's been installed.
  public var isInstalled: Bool {
    state.withLock { if case .installed = $0 { true } else { false } }
  }

  /// Puts the app in place at `destination`, as `replacing` allows: moved in beside it
  /// under a hidden name, then swapped into place in one step, so a failure leaves what
  /// was there as it was. An app there that's running is refused with `app-running`,
  /// naming its processes. A failed install leaves the app staged, to be installed again
  /// or discarded (docs/swift-api.md § "Installing").
  public func install(
    at destination: URL, replacing: BuildRequest.Destination.Replacing = .sameBundleID
  ) async throws {
    _ = try await Builder.offThePool { try self.installNow(at: destination, replacing: replacing) }
  }

  /// Removes the app and its staging folder (docs/swift-api.md § "Staging").
  public func discard() async throws {
    try await Builder.offThePool { try self.discardNow() }
  }

  /// Installs the app, returning whether something was replaced.
  func installNow(at destination: URL, replacing: BuildRequest.Destination.Replacing) throws
    -> Bool
  {
    let (folder, app) = try take("installed")
    let destination = Installing.normalized(destination)
    do {
      let replaced = try place(app, from: folder, at: destination, replacing: replacing)
      state.withLock { $0 = .installed(destination) }
      return replaced
    } catch {
      state.withLock { $0 = .staged(folder: folder, app: app) }
      throw WrappaError.mapped(error, on: destination.deletingLastPathComponent())
    }
  }

  func discardNow() throws {
    let (folder, _) = try take("discarded")
    do {
      try AppTree.removeTree(folder)
    } catch {
      state.withLock { $0 = .discarded }
      lock.release()
      throw error
    }
    state.withLock { $0 = .discarded }
    lock.release()
  }

  /// The staging folder and app, the state marked busy; fails unless it's staged.
  private func take(_ doing: String) throws -> (URL, URL) {
    try state.withLock { state in
      switch state {
      case .staged(let folder, let app):
        state = .busy(folder: folder, app: app)
        return (folder, app)
      case .busy:
        throw WrappaError(
          code: .invalidRequest, summary: "the staged app is being installed or discarded")
      case .installed(let url):
        throw WrappaError(
          code: .invalidRequest,
          summary: "the app can't be \(doing): it's installed at \(url.path(percentEncoded: false))"
        )
      case .discarded:
        throw WrappaError(
          code: .invalidRequest, summary: "the app can't be \(doing): it was discarded")
      }
    }
  }

  private func place(
    _ app: URL, from folder: URL, at destination: URL,
    replacing: BuildRequest.Destination.Replacing
  ) throws -> Bool {
    let appID = plan.app.id ?? ""
    try Installing.check(destination, replacing: replacing, appID: appID)
    try Installing.checkNotRunning(destination)
    // A destination whose folder isn't there yet has it made.
    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Moved in beside the destination, under a hidden name, unless it's there already.
    let beside = StagingPlaces.beside(destination, id: buildID)
    var placed = app
    let copied =
      !(Self.samePath(folder, beside) && app.lastPathComponent == destination.lastPathComponent)
    if copied {
      try lock.record(beside)
      do {
        try FileManager.default.createDirectory(at: beside, withIntermediateDirectories: true)
        placed = beside.appending(path: destination.lastPathComponent, directoryHint: .isDirectory)
        try FileManager.cloneOrCopy(app, to: placed)
      } catch {
        try? AppTree.removeTree(beside)
        try? lock.record(folder)
        throw error
      }
    }
    let replaced: Bool
    do {
      // Again just before the swap: the person may have opened it meanwhile.
      try Installing.check(destination, replacing: replacing, appID: appID)
      try Installing.checkNotRunning(destination)
      replaced = try Installing.swap(placed, into: destination)
    } catch {
      if copied {
        try? AppTree.removeTree(beside)
        try? lock.record(folder)
      }
      throw error
    }
    // What was replaced is now where the new app was, and goes with the staging folder.
    try? AppTree.removeTree(beside)
    if copied { try? AppTree.removeTree(folder) }
    lock.release()
    return replaced
  }

  private static func samePath(_ one: URL, _ other: URL) -> Bool {
    one.standardizedFileURL.path(percentEncoded: false).trimmingCharacters(in: ["/"])
      == other.standardizedFileURL.path(percentEncoded: false).trimmingCharacters(in: ["/"])
  }

  deinit {
    // One dropped without being installed or discarded is removed.
    let left: URL? = state.withLock { state in
      switch state {
      case .staged(let folder, _), .busy(let folder, _): folder
      default: nil
      }
    }
    guard let left else {
      lock.release()
      return
    }
    // Removed in the background, never on the thread that dropped it (docs/swift-api.md:
    // none blocks the main actor), its lock held until it's gone, so a process that ends
    // first leaves it for the next Wrappa.init.
    let lock = self.lock
    BackgroundRemoval.start {
      try? AppTree.removeTree(left)
      lock.release()
    }
  }
}

extension WrappaError {
  /// A failure as a `WrappaError`: one already is; a full disk is `no-space`, naming the
  /// volume `at` is on; anything else is given back as it is.
  static func mapped(_ error: any Error, on folder: URL) -> any Error {
    if error is WrappaError || error is CancellationError { return error }
    let nsError = error as NSError
    let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
    let full =
      (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC))
      || (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError)
      || (underlying?.domain == NSPOSIXErrorDomain && underlying?.code == Int(ENOSPC))
    guard full else { return error }
    var existing = folder
    while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)),
      existing.pathComponents.count > 1
    {
      existing.deleteLastPathComponent()
    }
    let volume =
      (try? existing.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? "its volume"
    var mapped = WrappaError(
      code: .noSpace, summary: "the disk \(volume) is full: \(error.localizedDescription)")
    mapped.volume = volume
    return mapped
  }
}
