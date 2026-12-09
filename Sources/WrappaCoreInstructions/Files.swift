import CryptoKit
import Foundation
import WrappaExtensionKit

/// A file's checksum, as `ADD --checksum` pins one: `sha256:<hex>` of its bytes
/// (docs/wrappfile/instructions.md § "ADD").
package enum FileChecksum {
  /// The checksum of a file's bytes.
  package static func of(_ file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
      hasher.update(data: chunk)
    }
    return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// Fails unless the file at a path matches a checksum. A folder's checksum, its NAR
  /// hash, comes in M3.
  package static func verify(_ path: URL, matches expected: String) throws {
    var isFolder: ObjCBool = false
    guard
      FileManager.default.fileExists(
        atPath: path.path(percentEncoded: false), isDirectory: &isFolder)
    else {
      throw Refusal("\(path.path(percentEncoded: false)) isn't there")
    }
    if isFolder.boolValue {
      throw Refusal("a folder's checksum isn't supported yet (M3)")
    }
    let actual = try of(path)
    guard actual.lowercased() == expected.lowercased() else {
      throw Refusal(
        "\(path.path(percentEncoded: false)) doesn't match its checksum: expected \(expected), found \(actual)"
      )
    }
  }
}

/// Copying into the tree as `ADD` does, which follows Docker's `COPY`
/// (docs/wrappfile/instructions.md § "ADD").
package enum FileCopy {
  /// Adds a file or folder of the Mac's at a path in the app.
  ///
  /// - A file goes at `destination`, or into it under its own name when it ends in `/`.
  /// - A folder's contents go into the folder `destination`, merged file by file.
  /// - A missing folder is made; what's there is replaced.
  /// - `mode`, if given, is set on each file and folder added; otherwise each keeps its own.
  package static func add(_ source: URL, to destination: String, in contents: URL, mode: Int?)
    throws
  {
    let manager = FileManager.default
    var isFolder: ObjCBool = false
    guard manager.fileExists(atPath: source.path(percentEncoded: false), isDirectory: &isFolder)
    else {
      throw Refusal("\(source.path(percentEncoded: false)) isn't there")
    }
    let target = try AppPath.resolve(destination, in: contents)
    if isFolder.boolValue {
      try merge(folder: source, into: target, mode: mode)
    } else {
      let file =
        destination.hasSuffix("/") ? target.appending(path: source.lastPathComponent) : target
      try manager.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try copy(source, to: file, mode: mode)
    }
  }

  private static func merge(folder source: URL, into target: URL, mode: Int?) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: target, withIntermediateDirectories: true)
    if let mode {
      try manager.setAttributes(
        [.posixPermissions: mode], ofItemAtPath: target.path(percentEncoded: false))
    }
    for name in try manager.contentsOfDirectory(atPath: source.path(percentEncoded: false)) {
      let from = source.appending(path: name)
      let to = target.appending(path: name)
      let values = try from.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      if values.isDirectory == true && values.isSymbolicLink != true {
        try merge(folder: from, into: to, mode: mode)
      } else {
        try copy(from, to: to, mode: mode)
      }
    }
  }

  /// Copies one file (or link), replacing what's there. On APFS, a copy is a clone.
  private static func copy(_ source: URL, to target: URL, mode: Int?) throws {
    let manager = FileManager.default
    if (try? target.checkResourceIsReachable()) == true
      || (try? manager.destinationOfSymbolicLink(atPath: target.path(percentEncoded: false))) != nil
    {
      try manager.removeItem(at: target)
    }
    try manager.copyItem(at: source, to: target)
    if let mode {
      try manager.setAttributes(
        [.posixPermissions: mode], ofItemAtPath: target.path(percentEncoded: false))
    }
  }
}

/// Paths in the app: relative, from its `Contents/`, with `..` its top level
/// (docs/wrappfile/paths.md § "Paths without a scheme").
package enum AppPath {
  /// A path in the app, written in full: `.` and `..` taken out, no trailing `/` but a
  /// path to a folder keeps one. Fails for a path that leaves the app.
  package static func normalize(_ path: String) throws -> String {
    var parts: [String] = []
    var depth = 0  // how far above Contents/ the path has gone: at most 1, the app's top
    for part in path.split(separator: "/", omittingEmptySubsequences: true) {
      switch part {
      case ".": continue
      case "..":
        if let last = parts.last, last != ".." {
          parts.removeLast()
        } else {
          depth += 1
          guard depth <= 1 else { throw Refusal("\(path) leaves the app") }
          parts.append("..")
        }
      default: parts.append(String(part))
      }
    }
    if path.hasPrefix("/") { throw Refusal("\(path) is the Mac's, not a path in the app") }
    let joined = parts.joined(separator: "/")
    return path.hasSuffix("/") && !joined.isEmpty ? joined + "/" : joined
  }

  /// The file URL of a path in the app, in a tree's `Contents/`.
  package static func resolve(_ path: String, in contents: URL) throws -> URL {
    let normalized = try normalize(path)
    return normalized.isEmpty ? contents : contents.appending(path: normalized)
  }
}
