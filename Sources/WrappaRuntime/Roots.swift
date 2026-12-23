import Foundation

/// The folders outside a build that wrappa's caches and records are found from: the
/// account's home, its temporary folder, and the shared download cache. Given rather than
/// read, so a test never writes to the real `~/Library` or `/Library`; the default is the
/// real one.
package struct Roots: Sendable, Hashable {
  /// The account's home folder, whose `Library/Caches/wrappa/` holds its own caches.
  package var home: URL
  /// The download cache every account shares:
  /// docs/building/what-builds-keep.md § "The download cache".
  package var sharedDownloads: URL
  /// The process's temporary folder, `$TMPDIR`, where session stores are:
  /// docs/wrapp/stores.md § "Where each lives".
  package var temporary: URL

  package init(
    home: URL, sharedDownloads: URL,
    temporary: URL = FileManager.default.temporaryDirectory
  ) {
    self.home = home
    self.sharedDownloads = sharedDownloads
    self.temporary = temporary
  }

  /// The real ones.
  package static var standard: Roots {
    Roots(
      home: FileManager.default.homeDirectoryForCurrentUser,
      sharedDownloads: URL(fileURLWithPath: "/Library/Caches/wrappa/downloads", isDirectory: true),
      temporary: FileManager.default.temporaryDirectory)
  }

  /// The account's own wrappa caches folder, `~/Library/Caches/wrappa/`.
  package var accountCaches: URL {
    home.appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory)
  }

  /// `~/Library/Application Support`.
  package var applicationSupport: URL {
    home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
  }

  /// `~/Library/Caches`.
  package var caches: URL {
    home.appending(path: "Library/Caches", directoryHint: .isDirectory)
  }
}
