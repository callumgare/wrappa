import Foundation

/// A path's real text, every link followed and `/private` kept (`/var/folders/…` as
/// `/private/var/folders/…`), as wrappa compares paths: the longest part that's there
/// resolved, and the rest as written, so a path not yet made compares with one that is.
/// Foundation's `standardizedFileURL` and `resolvingSymlinksInPath()` take `/private` off
/// only a path that's there, so two paths in one folder could be written two ways.
public func realPath(_ url: URL) -> String {
  realPath(url.path(percentEncoded: false))
}

/// `realPath(_:)` for a path's text.
public func realPath(_ path: String) -> String {
  var parts: [Substring] = []
  for part in path.split(separator: "/") {
    switch part {
    case ".": continue
    case "..": if !parts.isEmpty { parts.removeLast() }
    default: parts.append(part)
    }
  }
  var rest: [Substring] = []
  while true {
    let head = "/" + parts.joined(separator: "/")
    if let resolved = realpath(head, nil) {
      defer { free(resolved) }
      let base = String(cString: resolved)
      guard !rest.isEmpty else { return base }
      return (base == "/" ? "" : base) + "/" + rest.reversed().joined(separator: "/")
    }
    guard let last = parts.popLast() else { return head }
    rest.append(last)
  }
}

/// A folder's path as a substring of every way a program may be given it: its real path
/// with any leading `/private` taken off, which `/private/var/…` and `/var/…` both hold, for
/// finding it in another process's arguments.
public func pathAsEitherForm(_ url: URL) -> String {
  let real = realPath(url)
  return real.hasPrefix("/private/") ? String(real.dropFirst("/private".count)) : real
}
