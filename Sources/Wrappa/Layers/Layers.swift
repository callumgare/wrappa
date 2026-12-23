import Foundation
import Synchronization
import WrappaCoreInstructions
import os

/// When the layer cache is pruned (docs/swift-api.md § "Configuring" - `layerPruning`).
public enum LayerPruning: Sendable, Hashable {
  /// The policy docs/building/what-builds-keep.md § "Layers" gives: layers unused for
  /// 30 days, then the least recently used beyond 40 GB.
  case standard
  /// Other limits: layers unused for longer than `maxAge`, then the least recently used
  /// beyond `maxSize` bytes; nil for no limit.
  case limits(maxAge: Duration?, maxSize: Int64?)
  /// Never after a build: the caller prunes on its own schedule, with
  /// `wrappa.layers.prune(_:)`.
  case never

  /// Its limits: the age in seconds and the size in bytes; nil for none, and nil
  /// altogether for `.never`.
  var limits: (maxAge: TimeInterval?, maxSize: Int64?)? {
    switch self {
    case .standard: (30 * 24 * 60 * 60, 40 * 1_000_000_000)
    case .limits(let age, let size):
      (age.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 }, size)
    case .never: nil
    }
  }
}

/// An entry wrappa logs, given to `Configuration.log` and to `os.Logger`
/// (docs/swift-api.md § "Configuring" - `log`).
public struct LogEntry: Sendable, Hashable {
  /// The build's id, as its events carry it; nil for what no build logs.
  public var build: String?
  public var level: Level
  /// What it's about: `layers`, `locks`, `steps`, `downloads`, …
  public var category: String
  public var message: String

  public enum Level: String, Sendable, Hashable {
    case debug, info, notice, warning, error
  }

  public init(build: String?, level: Level, category: String, message: String) {
    self.build = build
    self.level = level
    self.category = category
    self.message = message
  }
}

extension Wrappa {
  /// Logs an entry: to the caller's `log`, and through `os.Logger`, subsystem `wrappa`,
  /// with the build's id as public text.
  func log(_ level: LogEntry.Level, _ category: String, _ message: String, build: String?) {
    configuration.log?(
      LogEntry(build: build, level: level, category: category, message: message))
    let logger = Logger(subsystem: "wrappa", category: category)
    let text = build.map { "[\($0)] \(message)" } ?? message
    switch level {
    case .debug: logger.debug("\(text, privacy: .public)")
    case .info: logger.info("\(text, privacy: .public)")
    case .notice: logger.notice("\(text, privacy: .public)")
    case .warning: logger.warning("\(text, privacy: .public)")
    case .error: logger.error("\(text, privacy: .public)")
    }
  }

  /// The layer cache: pruning it, or removing it all.
  /// docs/swift-api.md § "Stores and layers"
  public var layers: Layers { Layers(wrappa: self) }

  /// The layer cache's store.
  var layerStore: LayerStore {
    LayerStore(
      root: configuration.cachesFolder.appending(path: "layers", directoryHint: .isDirectory))
  }

  /// Prunes the layer cache by the configuration's policy, in the background, after a
  /// build: the build never waits for it (docs/building/what-builds-keep.md § "Layers").
  func pruneInBackground() {
    guard let limits = configuration.layerPruning.limits else { return }
    let store = layerStore
    let task = Task.detached(priority: .utility) {
      _ = try? store.prune(maxAge: limits.maxAge, maxSize: limits.maxSize)
    }
    pruning.withLock { $0.append(task) }
  }
}

/// The layer cache, as `wrappa clean layers` works on it. Neither touches a layer a
/// build is using.
/// docs/cli/clean.md § "wrappa clean layers"
public struct Layers: Sendable {
  let wrappa: Wrappa

  /// Prunes now, by a policy: `.standard`, or other limits. Returns how many layers were
  /// removed.
  @discardableResult
  public func prune(_ policy: LayerPruning) async throws -> Int {
    guard let limits = policy.limits else { return 0 }
    let store = wrappa.layerStore
    return try await Task.detached {
      try store.prune(maxAge: limits.maxAge, maxSize: limits.maxSize).count
    }.value
  }

  /// Removes every layer no build is using, and what's kept beside them: the hash cache
  /// and the interpreter record.
  public func removeAll() async throws {
    let store = wrappa.layerStore
    let caches = wrappa.configuration.cachesFolder
    try await Task.detached {
      _ = try store.removeAll()
      for beside in ["hashes", "layers-interpreters"] {
        try? AppTree.removeTree(caches.appending(path: beside, directoryHint: .isDirectory))
      }
    }.value
  }

  /// Waits for the pruning that builds started in the background to finish, as a process
  /// about to exit does (the CLI, after printing a build's result), and for the staging
  /// being removed in the background: abandoned staging `Wrappa.init` found, and
  /// `StagedApp`s dropped (docs/swift-api.md § "Staging").
  public func waitForPruning() async {
    let tasks = wrappa.pruning.withLock { tasks in
      defer { tasks = [] }
      return tasks
    }
    for task in tasks { await task.value }
    await BackgroundRemoval.waitForAll()
  }
}
