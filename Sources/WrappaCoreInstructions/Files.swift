import Foundation
import WrappaExtensionKit

/// A file's or folder's checksum, as `ADD --checksum` pins one
/// (docs/wrapp/instructions/add.md § "ADD").
package enum FileChecksum {
  /// The checksum of a file's bytes.
  package static func of(_ file: URL) throws -> String {
    try Checksum.ofFile(file).description
  }

  /// Fails unless what's at a path matches a checksum: a file's bytes, or a folder's NAR
  /// serialisation (the folder checksum). A mismatch names it `shown`, where what's
  /// checked is a copy of what was written (docs/wrapp/instructions/add.md § "ADD").
  package static func verify(_ path: URL, matches expected: String, shown: String? = nil)
    throws
  {
    var isFolder: ObjCBool = false
    guard
      FileManager.default.fileExists(
        atPath: path.path(percentEncoded: false), isDirectory: &isFolder)
    else {
      throw Refusal("\(path.path(percentEncoded: false)) isn't there")
    }
    let actual =
      isFolder.boolValue ? try NAR.checksum(of: path) : try Checksum.ofFile(path)
    guard actual.description == expected.lowercased() else {
      throw ChecksumMismatch(
        what: shown ?? path.path(percentEncoded: false), expected: expected,
        found: actual.description)
    }
  }
}

/// A file or folder that doesn't match its checksum: the hash found is carried apart from
/// the text a handler is told, so it never reaches one, as asking with a wrong checksum
/// would otherwise tell it a file's hash
/// (docs/extensions/extension-protocol.md § "`download`: getting a file").
package struct ChecksumMismatch: AnsweredToHandler, Sendable, CustomStringConvertible {
  package var what: String
  package var expected: String
  package var found: String

  package init(what: String, expected: String, found: String) {
    (self.what, self.expected, self.found) = (what, expected, found)
  }

  package var description: String {
    "\(what) doesn't match its checksum: expected \(expected), found \(found)"
  }

  package var forHandler: String { "\(what) doesn't match its checksum \(expected)" }
}

/// A failure whose text a handler is answered with is less than wrappa's own: what would
/// tell it what it may not read, such as a file's hash, left out
/// (docs/extensions/extension-protocol.md § "`download`: getting a file"). Whatever wraps
/// one keeps both texts, so the hash-bearing one never reaches a handler.
package protocol AnsweredToHandler: Error {
  var forHandler: String { get }
}

/// The text a handler is told of any error: less, where it carries what it may not learn.
package func toldToHandler(_ error: any Error) -> String {
  (error as? any AnsweredToHandler)?.forHandler ?? "\(error)"
}

/// The app being built, as the place every write must stay in: the build never writes
/// outside the app (docs/isolation.md § "Paths outside the app"), and a link in the tree,
/// which a step may make, mustn't lead a write out of it.
package struct AppTree: Sendable {
  /// The app's folder, its real path.
  package let root: URL

  /// The tree whose `Contents/` folder is given.
  package init(contents: URL) {
    root = Access.realPath(contents.deletingLastPathComponent())
  }

  /// The tree that is `folder` itself, nothing above it: a store's.
  package init(folder: URL) {
    root = Access.realPath(folder)
  }

  /// Where a write to `url` really lands: its folder's real path, and its name. Fails
  /// when that's outside the app.
  package func placeable(_ url: URL) throws -> URL {
    let folder = Access.realPath(url.deletingLastPathComponent())
    let target = folder.appending(path: url.lastPathComponent)
    guard contains(target) else {
      throw Refusal(
        "\(url.path(percentEncoded: false)) leads out of the app, through a link: nothing is written outside it"
      )
    }
    return target
  }

  /// Where a file at `url` really is, every link followed, the file's own included: what
  /// a write to it changes. Fails when that's outside the app.
  /// `shown` names it in a refusal: its path in the app.
  package func file(_ url: URL, shown: String? = nil) throws -> URL {
    let real = Access.realPath(url)
    guard contains(real) else {
      throw Refusal(
        "\(shown ?? url.path(percentEncoded: false)) leads out of the app, through a link: nothing is written outside it"
      )
    }
    return real
  }

  /// Makes a folder and any missing above it, each checked to be in the app. `shown`
  /// names what's made in it in a refusal.
  package func makeFolder(_ url: URL, shown: String? = nil) throws {
    let real = Access.realPath(url)
    guard contains(real) else {
      throw Refusal(
        "\(shown ?? url.path(percentEncoded: false)) leads out of the app, through a link: nothing is written outside it"
      )
    }
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
  }

  /// Removes what's at a path in the app, first making it writable, so a folder a step
  /// made read-only goes too.
  package func remove(_ url: URL) throws {
    let target = try placeable(url)
    try Self.removeTree(target)
  }

  /// Removes a file or folder, making each folder in it writable first.
  package static func removeTree(_ url: URL) throws {
    let manager = FileManager.default
    let path = url.path(percentEncoded: false)
    guard (try? manager.attributesOfItem(atPath: path)) != nil else { return }
    if let enumerator = manager.enumerator(atPath: path),
      (try? manager.destinationOfSymbolicLink(atPath: path)) == nil
    {
      try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
      for case let relative as String in enumerator {
        let item = url.appending(path: relative)
        let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values?.isDirectory == true && values?.isSymbolicLink != true {
          try? manager.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: item.path(percentEncoded: false))
        }
      }
    }
    try manager.removeItem(at: url)
  }

  /// Whether a real path is the app or in it. Both are compared as real paths: a URL's
  /// `standardizedFileURL` would turn `/private/var` back into `/var`.
  private func contains(_ url: URL) -> Bool {
    let parts = url.pathComponents
    let rootParts = root.pathComponents
    return parts.count > rootParts.count && Array(parts.prefix(rootParts.count)) == rootParts
      || parts == rootParts
  }
}

/// Copying into the tree as `ADD` does, which follows Docker's `COPY`
/// (docs/wrapp/instructions/add.md § "ADD").
package enum FileCopy {
  /// Adds a file or folder of the Mac's at a path in the app.
  ///
  /// - A file goes at `destination`, or into it under its own name when it ends in `/` or
  ///   is a folder already there.
  /// - A folder's contents go into the folder `destination`, merged file by file.
  /// - A missing folder is made; a file there is replaced, a folder never.
  /// - `mode`, if given, is set on each file and folder added; otherwise each keeps its own.
  @discardableResult
  package static func add(_ source: URL, to destination: String, in contents: URL, mode: Int?)
    throws -> [URL]
  {
    let manager = FileManager.default
    var isFolder: ObjCBool = false
    guard manager.fileExists(atPath: source.path(percentEncoded: false), isDirectory: &isFolder)
    else {
      throw Refusal("\(source.path(percentEncoded: false)) isn't there")
    }
    let tree = AppTree(contents: contents)
    let target = try AppPath.resolve(destination, in: contents)
    if isFolder.boolValue {
      var added: [URL] = []
      try merge(folder: source, into: target, mode: mode, tree: tree, added: &added)
      return added
    }
    var existingFolder: ObjCBool = false
    let intoFolder =
      destination.hasSuffix("/")
      || (manager.fileExists(
        atPath: target.path(percentEncoded: false), isDirectory: &existingFolder)
        && existingFolder.boolValue)
    let file = intoFolder ? target.appending(path: source.lastPathComponent) : target
    try tree.makeFolder(file.deletingLastPathComponent())
    return [try copy(source, to: file, mode: mode, tree: tree)]
  }

  private static func merge(
    folder source: URL, into target: URL, mode: Int?, tree: AppTree, added: inout [URL]
  ) throws {
    let manager = FileManager.default
    try tree.makeFolder(target)
    for name in try manager.contentsOfDirectory(atPath: source.path(percentEncoded: false)) {
      let from = source.appending(path: name)
      let to = target.appending(path: name)
      let values = try from.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      if values.isDirectory == true && values.isSymbolicLink != true {
        try merge(folder: from, into: to, mode: mode, tree: tree, added: &added)
      } else {
        added.append(try copy(from, to: to, mode: mode, tree: tree))
      }
    }
    // The folder's mode last, so a mode without the owner's write bit doesn't stop its
    // contents being copied in.
    if let mode {
      try manager.setAttributes(
        [.posixPermissions: mode],
        ofItemAtPath: Access.realPath(target).path(percentEncoded: false))
    }
  }

  /// Copies one file (or link), replacing a file or link there; a folder there is never
  /// replaced. On APFS, a copy is a clone.
  private static func copy(_ source: URL, to target: URL, mode: Int?, tree: AppTree) throws
    -> URL
  {
    let manager = FileManager.default
    let place = try tree.placeable(target)
    let path = place.path(percentEncoded: false)
    if let attributes = try? manager.attributesOfItem(atPath: path) {
      if attributes[.type] as? FileAttributeType == .typeDirectory {
        throw Refusal(
          "\(target.lastPathComponent) is a folder in the app, which a file can't replace")
      }
      try manager.removeItem(at: place)
    }
    try manager.copyItem(at: source, to: place)
    if let mode {
      try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
    }
    return place
  }
}

/// Paths in the app: relative, from its `Contents/`, with `..` its top level
/// (docs/wrapp/paths.md § "Paths without a scheme").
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
