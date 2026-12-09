import Foundation

/// Where the repository is, found from this file's own path.
///
/// Tests find `docs/` and `Tests/Fixtures/` this way rather than as resources, as
/// SwiftPM won't copy resources from outside a target's folder. `#filePath` is
/// absolute under `swift test`; `#file` is short in Swift 6 mode.
public enum Repo {
  /// The repository's root folder.
  public static let root: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // WrappaTestSupport
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()

  /// `docs/`.
  public static var docs: URL { root.appending(path: "docs", directoryHint: .isDirectory) }

  /// `Tests/Fixtures/`.
  public static var fixtures: URL {
    root.appending(path: "Tests/Fixtures", directoryHint: .isDirectory)
  }
}
