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
  /// or is empty (docs/wrappfile/instructions.md § "ADD" - a download's name).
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
