import Foundation

/// How a `Wrappa` is set up (docs/swift-api.md § "Configuring").
public struct Configuration: Sendable {
  /// Where builds keep what they keep between builds.
  public var caches: Caches
  /// What a step's `PATH` is worked out from; the process's own by default.
  public var searchPath: [String]
  /// A folder holding wrappa's resource bundle (`wrappa_Wrappa.bundle`), for a caller that
  /// packaged it somewhere wrappa doesn't look: beside the binary wrappa is linked into,
  /// beside the main executable, and in the main bundle's resources.
  public var resourceFolder: URL?
  /// The Mac a plan is made for, given rather than read: for tests.
  package var mac: Mac?

  public init(
    caches: Caches = .standard,
    searchPath: [String] = ProcessInfo.processInfo.environment["PATH"].map {
      $0.split(separator: ":").map(String.init)
    } ?? [],
    resourceFolder: URL? = nil
  ) {
    self.caches = caches
    self.searchPath = searchPath
    self.resourceFolder = resourceFolder
  }

  /// Where builds keep what they keep.
  public enum Caches: Sendable, Hashable {
    /// The places docs/building/caching.md names, in the account's caches folder.
    case standard
    /// One folder of the caller's, shared with nothing, as a test wants.
    case isolated(at: URL)

    /// The folder wrappa keeps its caches in.
    var folder: URL {
      switch self {
      case .standard:
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
          .appending(path: "wrappa", directoryHint: .isDirectory)
      case .isolated(let folder): folder
      }
    }
  }
}
