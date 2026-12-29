import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

/// How a `Wrappa` is set up (docs/swift-api.md § "Configuring").
public struct Configuration: Sendable {
  /// The core modules the program includes, each bringing those it uses: what a
  /// `.wap` file's `USE <name>` may import (docs/swift-api.md § "Configuring").
  public var coreModules: [any CoreModule.Type]
  /// Where builds keep what they keep between builds.
  public var caches: Caches
  /// Asked for a pinned file by its checksum before the download cache and the network
  /// (docs/swift-api.md § "Configuring").
  public var downloadProviders: [any DownloadProvider]
  /// What a step's programs are looked up on and its `PATH` worked out from; the
  /// process's own by default (docs/isolation.md § "The search path").
  public var searchPath: SearchPath
  /// A folder holding wrappa's resource bundle (`wrappa_Wrappa.bundle`), for a caller that
  /// packaged it somewhere wrappa doesn't look: beside the binary wrappa is linked into,
  /// beside the main executable, and in the main bundle's resources.
  public var resourceFolder: URL?
  /// Given every entry wrappa logs: a layer missed and why, a hint not followed, a layer
  /// copied rather than cloned (docs/swift-api.md § "Configuring").
  public var log: (@Sendable (LogEntry) -> Void)?
  /// When the layer cache is pruned: after each build, in the background, by this policy
  /// (docs/building/what-builds-keep.md § "Layers" - pruned by use).
  public var layerPruning: LayerPruning
  /// The caller's own kit types, answering their asking actions in its process when
  /// their revision is the registered program's (docs/swift-api.md § "In-process handlers").
  public var inProcess: [any WrappaHandler.Type]
  /// The Mac a plan is made for, given rather than read: for tests.
  package var mac: Mac?
  /// The account's home and the shared download cache, given rather than read: for tests.
  package var roots: Roots = .standard
  /// How often a build's watchers are looked at, in seconds: once a second
  /// (docs/wrapp/variables-and-signals.md § "Signals"); tests look more often.
  package var watchInterval: Double = 1
  /// What a core module's work is given in its environment at build besides its `PATH`:
  /// tests' stand-ins, such as `WRAPPA_TEST_ROSETTA`, which a debug build's core modules
  /// read (docs/testing.md § "testcore and the modules' stand-ins").
  package var coreModuleEnvironment: [String: String] = [:]

  public init(
    coreModules: [any CoreModule.Type] = [],
    caches: Caches = .standard,
    downloadProviders: [any DownloadProvider] = [],
    searchPath: SearchPath = .process,
    resourceFolder: URL? = nil,
    log: (@Sendable (LogEntry) -> Void)? = nil,
    layerPruning: LayerPruning = .standard,
    inProcess: [any WrappaHandler.Type] = []
  ) {
    self.coreModules = coreModules
    self.caches = caches
    self.downloadProviders = downloadProviders
    self.searchPath = searchPath
    self.resourceFolder = resourceFolder
    self.log = log
    self.layerPruning = layerPruning
    self.inProcess = inProcess
  }

  /// A search path: the caller's own process's `PATH`, or folders it gives, such as the
  /// person's shell's, as a GUI app started by `launchd` has only macOS's own
  /// (docs/swift-api.md § "Configuring").
  public enum SearchPath: Sendable, Hashable {
    case process
    case explicit([String])

    /// Its folders, in order.
    public var folders: [String] {
      switch self {
      case .process:
        ProcessInfo.processInfo.environment["PATH"].map {
          $0.split(separator: ":").map(String.init)
        } ?? []
      case .explicit(let folders): folders
      }
    }
  }

  /// Where builds keep what they keep.
  public enum Caches: Sendable, Hashable {
    /// The places docs/building/what-builds-keep.md names, in the account's caches folder.
    case standard
    /// One folder of the caller's, shared with nothing, as a test wants.
    case isolated(at: URL)
  }

  /// The folder wrappa keeps its caches in: the account's `~/Library/Caches/wrappa/`, its
  /// home as the roots give it, or the isolated folder.
  var cachesFolder: URL {
    switch caches {
    case .standard: roots.accountCaches
    case .isolated(let folder): folder
    }
  }

  /// Everything wrappa reads and writes of the account's and the Mac's, the caches
  /// included, put under one folder of the caller's: a home, a shared download cache and
  /// a temporary folder. For tests of a program built on wrappa (the CLI's) that must
  /// never touch the real ones; not for anything else.
  @_spi(Testing) public mutating func isolate(under folder: URL) throws {
    let roots = Roots(
      home: folder.appending(path: "home", directoryHint: .isDirectory),
      sharedDownloads: folder.appending(path: "shared-downloads", directoryHint: .isDirectory),
      temporary: folder.appending(path: "tmp", directoryHint: .isDirectory))
    for made in [roots.home, roots.sharedDownloads, roots.temporary] {
      try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    }
    self.roots = roots
    caches = .standard
  }

  /// The download cache (docs/building/what-builds-keep.md § "The download cache"): shared by
  /// every account, with the account's own as its fallback; or the isolated folder's.
  var downloadCache: DownloadCache {
    switch caches {
    case .standard:
      .standard(shared: roots.sharedDownloads, accountCaches: roots.accountCaches)
    case .isolated(let folder): .isolated(at: folder)
    }
  }
}

/// Gives pinned files by their checksum, such as a game's shipped downloads. What one
/// gives is checked against the checksum as any download is; a file that doesn't match is
/// passed over, with a warning (docs/swift-api.md § "Configuring").
public protocol DownloadProvider: Sendable {
  /// The file for a checksum, or nil when it has none.
  func file(for checksum: Checksum) async throws -> URL?
}
