import Foundation

/// Paths on the Mac as `WineKit`, `WineHostKit` and `DiskImages` read them: by their text,
/// or as real paths. Foundation's `standardizedFileURL`, `standardizingPath` and
/// `resolvingSymlinksInPath()` take a leading `/private` off a path under `/private/tmp`,
/// `/private/var` or `/private/etc` that's also there without it, but only when it exists,
/// so two paths in one folder can come out written two ways; these keep `/private`.
///
/// Here because it's the one target beneath all three, as each stands alone; the
/// extension kit, which stands alone too, has its own (`HostPath`, `Access.realPath`).
package enum MacPath {
  /// An absolute path with `.` and `..` taken out by its text alone, no link followed and
  /// no trailing `/`.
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

  /// A file URL's normalized path's text.
  package static func text(_ url: URL) -> String {
    normalized(url.absoluteURL.path(percentEncoded: false))
  }

  /// The real path, as the kernel checks it: every link followed, `/var` as
  /// `/private/var`. A path that isn't there has its longest existing parent resolved.
  package static func real(_ url: URL) -> URL {
    var path = text(url)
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
    return normalized(url)
  }

  /// The real path's text, with no trailing `/`.
  package static func realText(_ url: URL) -> String {
    normalized(real(url).path(percentEncoded: false))
  }

  /// Whether `path` is `folder` or inside it, both read as real paths.
  package static func isAtOrInside(_ path: URL, _ folder: URL) -> Bool {
    let inside = real(path).pathComponents
    let outer = real(folder).pathComponents
    return inside.count >= outer.count && Array(inside.prefix(outer.count)) == outer
  }
}
