import Foundation

/// A path from the command line, made absolute from the current directory, `.` and `..`
/// taken out by its text.
func absolute(_ path: String) -> URL {
  normalized(URL(fileURLWithPath: path, relativeTo: URL.currentDirectory()))
}

/// A file URL with `.` and `..` taken out by its text alone, no link followed. Foundation's
/// `standardizedFileURL` would take a leading `/private` off a path that exists, and not
/// off one that doesn't, so two paths in one folder could be written two ways.
func normalized(_ url: URL) -> URL {
  var parts: [Substring] = []
  for part in url.absoluteURL.path(percentEncoded: false).split(separator: "/") {
    switch part {
    case ".": continue
    case "..": if !parts.isEmpty { parts.removeLast() }
    default: parts.append(part)
    }
  }
  return URL(fileURLWithPath: "/" + parts.joined(separator: "/"))
}

/// The real path of a file or folder that's there, every link followed (`/var` as
/// `/private/var`); the path normalized when it can't be resolved.
func realPath(_ url: URL) -> URL {
  let path = normalized(url).path(percentEncoded: false)
  guard let resolved = realpath(path, nil) else { return normalized(url) }
  defer { free(resolved) }
  return URL(fileURLWithPath: String(cString: resolved))
}
