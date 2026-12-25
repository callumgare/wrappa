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
    var path = HostPath.normalized(url.absoluteURL.path(percentEncoded: false))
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
    return HostPath.normalized(url)
  }

  /// The real path of the folder a path is in, and its name as written: where the path
  /// itself is, a link at it not followed.
  package static func realPath(_ url: URL, followingLast: Bool) -> URL {
    let written = HostPath.normalized(url)
    guard !followingLast, written.path(percentEncoded: false) != "/" else {
      return realPath(written)
    }
    return realPath(written.deletingLastPathComponent())
      .appending(path: written.lastPathComponent)
  }

  /// The real path's text, with no trailing `/`, as a plan writes it.
  package static func realPathText(_ url: URL, followingLast: Bool = true) -> String {
    HostPath.normalized(realPath(url, followingLast: followingLast).path(percentEncoded: false))
  }

  private static func isWithin(_ path: [String], _ folder: [String]) -> Bool {
    path.count >= folder.count && Array(path.prefix(folder.count)) == folder
  }
}

/// Reading host-relative paths: relative in the `.wap` file's folder, absolute as they are
/// (docs/wrapp/paths.md § "Paths without a scheme").
package enum HostPath {
  /// A host-relative path written in full: absolute, `.` and `..` taken out. One written
  /// as a folder, ending in `/` or `/.` (or `.` alone), keeps a trailing `/`, as `ADD` reads
  /// it (docs/wrapp/instructions/add.md § "ADD").
  package static func full(_ path: String, folder: URL) -> String {
    let full =
      path.hasPrefix("/")
      ? path : folder.absoluteURL.path(percentEncoded: false) + "/" + path
    let normalized = Self.normalized(full)
    return writtenAsFolder(path) && normalized != "/" ? normalized + "/" : normalized
  }

  /// Whether a path is written as a folder's contents, as `cp` reads its source: ending in
  /// `/` or `/.`, or `.` alone.
  package static func writtenAsFolder(_ path: String) -> Bool {
    path.hasSuffix("/") || path.hasSuffix("/.") || path == "."
  }

  /// An absolute path with `.` and `..` taken out by its text alone, no link followed and
  /// no trailing `/`. Unlike `standardizedFileURL`, it keeps `/private`, which Foundation
  /// takes off a path under `/private/tmp`, `/private/var` or `/private/etc` that's also
  /// there without it, so a real path stays real.
  package static func normalized(_ path: String) -> String {
    var parts: [Substring] = []
    for part in path.split(separator: "/") {
      switch part {
      case ".": continue
      case "..": if !parts.isEmpty { parts.removeLast() }
      default: parts.append(part)
      }
    }
    return "/" + parts.joined(separator: "/")
  }

  /// A file URL's path normalized, as `normalized(_:)` a path's.
  package static func normalized(_ url: URL) -> URL {
    URL(fileURLWithPath: normalized(url.absoluteURL.path(percentEncoded: false)))
  }
}

extension Access {
  /// Whether any request is allowed (`--allow-net-req=*`).
  package var allowsAnyRequest: Bool { requests.contains("*") }

  /// Whether wrappa may request a URL: it's at or beneath an allowed request once both
  /// are resolved, or on a host allowed alone (docs/isolation.md § "Allowed requests",
  /// § "How a URL is resolved"). A pinned request needs no allowing, which is the
  /// caller's to know.
  package func allowsRequest(_ url: String) -> Bool {
    if allowsAnyRequest { return true }
    // A registered path scheme's handler may need another scheme's URL (`ftp://…`),
    // compared as an http one is (docs/isolation.md § "How a URL is resolved").
    guard let resolved = RequestURL(url, anyScheme: true) else { return false }
    return requests.contains { allowed in
      if !allowed.contains("://") {
        // A host alone allows every https and http URL on it, on any port.
        return ["http", "https"].contains(resolved.scheme) && resolved.host == allowed.lowercased()
      }
      guard let base = RequestURL(allowed, anyScheme: true) else { return false }
      return resolved.isAtOrBeneath(base)
    }
  }
}

/// A URL as it's compared (docs/isolation.md § "How a URL is resolved"): its scheme and
/// host in lower case, a default port dropped, `.` and `..` segments taken out, and its
/// segments percent-decoded, so one encoding of a name matches another. A query and
/// fragment are left out. A segment holding an encoded `/`, or that's `.` or `..` only
/// once decoded, is ambiguous: what a server makes of it can't be known.
package struct RequestURL: Sendable, Hashable {
  package var scheme: String
  package var host: String
  package var port: Int?
  package var segments: [String]
  /// Whether a segment holds an encoded `/` (`%2F`) or is an encoded `.` or `..`
  /// (`%2e%2e`): such a URL is never at or beneath another.
  package var isAmbiguous = false

  /// An `http` or `https` URL, resolved; nil for anything else, or, with `anyScheme`,
  /// for anything without a host.
  package init?(_ text: String, anyScheme: Bool = false) {
    guard let components = URLComponents(string: text),
      let scheme = components.scheme?.lowercased(),
      anyScheme || ["http", "https"].contains(scheme),
      let host = components.host?.lowercased(), !host.isEmpty
    else { return nil }
    self.scheme = scheme
    self.host = host
    let defaultPort = scheme == "https" ? 443 : 80
    port = components.port == defaultPort ? nil : components.port
    var segments: [String] = []
    for raw in components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
      .dropFirst()
    {
      let segment = String(raw).removingPercentEncoding ?? String(raw)
      if segment != raw && (segment.contains("/") || segment == "." || segment == "..") {
        isAmbiguous = true
      }
      switch segment {
      case ".": continue
      case "..": if !segments.isEmpty { segments.removeLast() }
      default: segments.append(segment)
      }
    }
    // A trailing `/` names the folder it ends: `/a/b/` is `/a/b`.
    while segments.last == "" { segments.removeLast() }
    self.segments = segments
  }

  /// Whether it's the same as another, or beneath it, segment by segment: `/a/b1` isn't
  /// beneath `/a/b`.
  package func isAtOrBeneath(_ base: RequestURL) -> Bool {
    !isAmbiguous && !base.isAmbiguous && scheme == base.scheme && host == base.host
      && port == base.port
      && segments.count >= base.segments.count
      && Array(segments.prefix(base.segments.count)) == base.segments
  }

  /// Its last segment, percent-decoded: a download's name. Nil when the path ends in `/`
  /// or is empty (docs/wrapp/instructions/add.md § "ADD" - a download's name).
  package static func name(of text: String) -> String? {
    guard let components = URLComponents(string: text) else { return nil }
    let path = components.percentEncodedPath
    guard !path.isEmpty, !path.hasSuffix("/"),
      let last = path.split(separator: "/").last
    else { return nil }
    let name = String(last).removingPercentEncoding ?? String(last)
    return name.isEmpty || name == "." || name == ".." || name.contains("/") ? nil : name
  }
}
