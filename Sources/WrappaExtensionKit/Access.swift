import Foundation

/// What a build may reach outside the app, as whoever runs it allowed: paths and
/// requests (docs/isolation.md § "Allowed paths", § "Allowed requests").
package struct Access: Sendable, Hashable {
  /// Folders and files the build may read, absolute; `*` allows any.
  package var paths: [String]
  /// URLs the build may request; `*` allows any.
  package var requests: [String]

  package init(paths: [String] = [], requests: [String] = []) {
    self.paths = paths
    self.requests = requests
  }

  /// Whether any path is allowed (`--allow-path=*`).
  package var allowsAnyPath: Bool { paths.contains("*") }

  /// Whether a path of the Mac's may be read: it's beneath an allowed path once both are
  /// fully resolved, compared component by component
  /// (docs/isolation.md § "How a path is resolved").
  package func allows(_ path: URL) -> Bool {
    if allowsAnyPath { return true }
    let resolved = Self.resolved(path)
    return paths.contains { allowed in
      Self.isWithin(resolved, Self.resolved(URL(fileURLWithPath: allowed)))
    }
  }

  /// A path made absolute, `.` and `..` taken out, and every link followed.
  package static func resolved(_ path: URL) -> [String] {
    realPath(path).pathComponents
  }

  /// The real path, as the kernel checks it: every link followed, `/var` as
  /// `/private/var`. (`URL.resolvingSymlinksInPath()` takes `/private` back off.) A path
  /// that isn't there has its longest existing parent resolved.
  package static func realPath(_ url: URL) -> URL {
    var path = url.standardizedFileURL.path(percentEncoded: false)
    var missing: [String] = []
    while path != "/" {
      if let resolved = realpath(path, nil) {
        defer { free(resolved) }
        var real = URL(fileURLWithPath: String(cString: resolved))
        for part in missing.reversed() { real.append(path: part) }
        return real
      }
      missing.append((path as NSString).lastPathComponent)
      path = (path as NSString).deletingLastPathComponent
    }
    return url.standardizedFileURL
  }

  private static func isWithin(_ path: [String], _ folder: [String]) -> Bool {
    path.count >= folder.count && Array(path.prefix(folder.count)) == folder
  }
}

/// Reading host-relative paths: relative in the Wrappfile's folder, absolute as they are
/// (docs/wrappfile/paths.md § "Paths without a scheme").
package enum HostPath {
  /// A host-relative path written in full: absolute, `.` and `..` taken out.
  package static func full(_ path: String, folder: URL) -> String {
    let url =
      path.hasPrefix("/")
      ? URL(fileURLWithPath: path) : folder.appending(path: path)
    var full = url.standardizedFileURL.path(percentEncoded: false)
    if full.count > 1 && full.hasSuffix("/") && !path.hasSuffix("/") {
      full.removeLast()
    }
    return full
  }
}
