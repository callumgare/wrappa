import Foundation
import WrappaExtensionKit

/// An executable handler's implementation, as a `REGISTER` reads it: the file that runs,
/// what was registered, its checksum, and what its planning sandbox must let it read
/// (docs/extensions/executable-handlers.md § "Registering one").
///
/// In the package's lowest shared layer, so the planner reads one from a `REGISTER` line
/// and the executor runs it, neither depending on the other.
package struct HandlerImplementation: Sendable, Hashable {
  /// The file that runs: an executable, a script, or an artifact bundle's variant for
  /// the Mac.
  package var program: URL
  /// What was registered, as messages name it: its path, made absolute.
  package var shown: String
  /// `sha256:<hex>` of what was registered: a file's bytes, a bundle's folder checksum.
  /// Its signatures are cached against it. Nil for one given straight (in tests).
  package var checksum: String?
  /// What it may read beyond the Mac's own files while it's asked: itself (a bundle, all
  /// of it), its interpreter's installation, the libraries they load, and what the build
  /// may read (docs/extensions/extension-protocol.md § "The planning sandbox").
  package var reads: [URL]
  /// Links met on the way to it or its interpreter, allowed exactly as they are.
  package var exact: [URL]
  /// The folders its `PATH` starts with: where its interpreter was found by `env`.
  package var pathFolders: [String]

  package init(
    program: URL, shown: String, checksum: String?, reads: [URL], exact: [URL] = [],
    pathFolders: [String] = []
  ) {
    self.program = program
    self.shown = shown
    self.checksum = checksum
    self.reads = reads
    self.exact = exact
    self.pathFolders = pathFolders
  }

  /// A program at a path, run as it is, reading only itself.
  package static func executable(_ url: URL) -> HandlerImplementation {
    HandlerImplementation(
      program: url, shown: url.path(percentEncoded: false), checksum: nil, reads: [url])
  }
}

/// Why a handler can't be used, with the check that found it, or why asking it failed:
/// docs/cli.md § "Check ids"
package struct HandlerFailure: Error, Sendable, Hashable, CustomStringConvertible {
  package var check: String
  package var message: String

  package init(_ check: String, _ message: String) {
    self.check = check
    self.message = message
  }

  package var description: String { message }

  static func mismatch(_ shown: String, expected: String, found: Checksum) -> HandlerFailure {
    HandlerFailure(
      "checksum-mismatch",
      "the handler \(shown) doesn't match its checksum: expected \(expected), found \(found)")
  }
}

/// A private folder pinned handlers are copied into, and run from: each copy is checked
/// against its checksum once made, so a file swapped at the registered path after it's
/// read is never run (docs/extensions/executable-handlers.md § "Registering one"). The
/// folder is the owner's alone (0700), each copy read-only; it's removed with this.
package final class HandlerCopies: Sendable {
  package let folder: URL
  private let lock = NSLock()

  /// A new folder in `parent`.
  package init(in parent: URL = FileManager.default.temporaryDirectory) {
    folder = parent.appending(
      path: "wrappa-handlers-\(UUID().uuidString)", directoryHint: .isDirectory)
  }

  deinit {
    Self.makeRemovable(folder)
    try? FileManager.default.removeItem(at: folder)
  }

  /// A copy of `source` (a file or a bundle's folder) matching `checksum`, and its
  /// checksum: made the first time, and kept by checksum after.
  func copy(_ source: URL, shown: String, checksum expected: String)
    throws(HandlerFailure) -> (URL, Checksum)
  {
    do {
      return try lock.withLock { () throws -> (URL, Checksum) in
        let manager = FileManager.default
        if !manager.fileExists(atPath: folder.path(percentEncoded: false)) {
          try manager.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        }
        let name = source.lastPathComponent
        let kept = folder.appending(
          path: expected.lowercased().replacingOccurrences(
            of: "sha256:", with: "")
        ).appending(path: name)
        if let pinned = Checksum(expected),
          manager.fileExists(atPath: kept.path(percentEncoded: false))
        {
          return (kept, pinned)
        }
        let making = folder.appending(path: "making-\(UUID().uuidString)")
        try manager.createDirectory(
          at: making, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
          Self.makeRemovable(making)
          try? manager.removeItem(at: making)
        }
        let copy = making.appending(path: name)
        try manager.copyItem(at: source.resolvingSymlinksInPath(), to: copy)
        Self.makeReadOnly(copy)
        let found = try Checksum.ofSynchronously(copy)
        guard found.description == expected.lowercased() else {
          throw HandlerFailure.mismatch(shown, expected: expected, found: found)
        }
        try manager.createDirectory(
          at: kept.deletingLastPathComponent(), withIntermediateDirectories: false,
          attributes: [.posixPermissions: 0o700])
        try manager.moveItem(at: copy, to: kept)
        return (kept, found)
      }
    } catch let failure as HandlerFailure {
      throw failure
    } catch {
      throw HandlerFailure("file-missing", "the handler \(shown) can't be read: \(error)")
    }
  }

  /// Takes write permission away from a copy: files 0500 or 0400 (as they were
  /// executable or not, which the folder checksum records), folders 0500.
  private static func makeReadOnly(_ url: URL) {
    let path = url.path(percentEncoded: false)
    var info = stat()
    guard lstat(path, &info) == 0 else { return }
    switch info.st_mode & S_IFMT {
    case S_IFDIR:
      for child in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
        makeReadOnly(url.appending(path: child))
      }
      chmod(path, 0o500)
    case S_IFREG:
      chmod(path, info.st_mode & S_IXUSR != 0 ? 0o500 : 0o400)
    default: break
    }
  }

  /// Gives folders write permission back, so they can be removed.
  private static func makeRemovable(_ url: URL) {
    let path = url.path(percentEncoded: false)
    var info = stat()
    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
    chmod(path, 0o700)
    for child in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
      makeRemovable(url.appending(path: child))
    }
  }
}

extension HandlerImplementation {
  /// Reads a `REGISTER`'s path: relative in the registering file's folder, read only when
  /// the build allows it, pinned by `checksum`, or (in `access`) inside an input's path; an
  /// executable, a script whose interpreter is found as a `RUN`'s program is, or an
  /// artifact bundle, its variant for `arch`. A Swift package's folder is refused
  /// (docs/extensions/executable-handlers.md § "Registering one").
  ///
  /// A pinned one is copied into `copies` and its copy checked and run, so what runs is
  /// what was checked, however the file at its path changes later.
  package static func read(
    path: String, checksum: String?, folder: URL, access: Access, arch: String,
    searchPath: [String], copies: HandlerCopies? = nil
  ) throws(HandlerFailure) -> HandlerImplementation {
    let shown = HostPath.full(path, folder: folder)
    var full = URL(fileURLWithPath: shown)
    // Not allowed is said the same whether or not it's there.
    if checksum == nil && !access.allows(full) {
      throw HandlerFailure(
        "path-not-allowed",
        "the handler \(shown) is outside the app, and nothing allows reading it: allow its "
          + "folder (--allow-path), or pin it with --checksum")
    }
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: shown, isDirectory: &isFolder) else {
      throw HandlerFailure("file-missing", "the handler \(shown) isn't there")
    }
    let found: Checksum
    if let checksum, let copies {
      (full, found) = try copies.copy(full, shown: shown, checksum: checksum)
    } else {
      do {
        found = try Checksum.ofSynchronously(full)
      } catch {
        throw HandlerFailure("file-missing", "the handler \(shown) can't be read: \(error)")
      }
      if let checksum, found.description != checksum.lowercased() {
        throw HandlerFailure.mismatch(shown, expected: checksum, found: found)
      }
    }
    var program = full
    var reads = access.paths.contains("*") ? [URL(fileURLWithPath: "/")] : []
    reads += access.paths.filter { $0 != "*" }.map { URL(fileURLWithPath: $0) }
    if isFolder.boolValue {
      program = try bundleProgram(full, shown: shown, arch: arch)
      reads.append(full)
    }
    guard ProgramResolver.isExecutableFile(program.path(percentEncoded: false)) else {
      throw HandlerFailure(
        "handler-unusable",
        "the handler \(program.path(percentEncoded: false)) isn't an executable file")
    }
    let resolver = ProgramResolver(searchPath: searchPath, access: access)
    let resolved: ResolvedProgram?
    do throws(ProgramNotFound) {
      resolved = try resolver.resolve(program.path(percentEncoded: false))
    } catch {
      let check = error.check == "program-not-found" ? error.check : "handler-unusable"
      throw HandlerFailure(check, "the handler \(shown): \(error.message)")
    }
    var implementation = HandlerImplementation(
      program: program, shown: shown, checksum: found.description, reads: reads + [program])
    if let resolved {
      let allowed = resolved.allowed
      implementation.reads += allowed.paths.map { URL(fileURLWithPath: $0) }
      implementation.exact += allowed.exact.map { URL(fileURLWithPath: $0) }
      if case .program(let interpreter) = resolved.interpreter, let folder = interpreter.folder {
        implementation.pathFolders.append(folder)
      }
    }
    return implementation
  }

  /// The executable a folder gives: an artifact bundle's variant for the Mac; anything
  /// else is refused, a Swift package's folder saying why.
  private static func bundleProgram(_ folder: URL, shown: String, arch: String)
    throws(HandlerFailure) -> URL
  {
    let manager = FileManager.default
    guard folder.pathExtension == "artifactbundle" else {
      if manager.fileExists(
        atPath: folder.appending(path: "Package.swift").path(percentEncoded: false))
      {
        throw HandlerFailure(
          "handler-unusable",
          "the handler \(shown) is a Swift package's folder, which wrappa doesn't compile, as "
            + "that needs Xcode's tools: register the program it builds, or an artifact bundle")
      }
      throw HandlerFailure(
        "handler-unusable",
        "the handler \(shown) is a folder, neither a program nor an artifact bundle")
    }
    let path: String
    do {
      let data = try Data(contentsOf: folder.appending(path: "info.json"))
      path = try ArtifactBundle(infoJSON: data).executable(forArch: arch)
    } catch let failure as HandlerFailure {
      throw HandlerFailure(failure.check, "the artifact bundle \(shown): \(failure.message)")
    } catch {
      throw HandlerFailure(
        "handler-unusable", "the artifact bundle \(shown) has no info.json it can read: \(error)")
    }
    let program = folder.appending(path: path)
    let inside = Access.realPath(folder).path(percentEncoded: false)
    guard
      Access.realPath(program).path(percentEncoded: false)
        .hasPrefix(inside.hasSuffix("/") ? inside : inside + "/")
    else {
      throw HandlerFailure(
        "handler-unusable", "the artifact bundle \(shown) names \(path), which leaves it")
    }
    return program
  }
}

/// A SwiftPM artifact bundle's `info.json` (schema 1.0): it must list exactly one artifact,
/// of type `executable`, and the variant used is the one whose `supportedTriples` holds
/// the Mac's (docs/extensions/executable-handlers.md § "Registering one").
package struct ArtifactBundle: Sendable {
  package var artifacts: [String: JSONValue]

  package init(infoJSON: Data) throws(HandlerFailure) {
    guard let json = try? JSONDecoder().decode(JSONValue.self, from: infoJSON),
      case .object(let artifacts)? = json["artifacts"]
    else {
      throw HandlerFailure("handler-unusable", "its info.json lists no artifacts")
    }
    self.artifacts = artifacts
  }

  /// The executable's path in the bundle for a Mac of `arch` (`arm64`, `x86_64`).
  package func executable(forArch arch: String) throws(HandlerFailure) -> String {
    guard artifacts.count == 1, let (name, artifact) = artifacts.first else {
      throw HandlerFailure(
        "handler-unusable",
        "its info.json lists \(artifacts.count) artifacts, where a handler's has exactly one")
    }
    guard artifact["type"]?.stringValue == "executable" else {
      throw HandlerFailure(
        "handler-unusable",
        "its artifact \(name) is of type \(artifact["type"]?.stringValue ?? "none"), not executable"
      )
    }
    let triple = "\(arch)-apple-macosx"
    for variant in artifact["variants"]?.arrayValue ?? [] {
      let triples = variant["supportedTriples"]?.arrayValue?.compactMap(\.stringValue) ?? []
      if triples.contains(triple), let path = variant["path"]?.stringValue {
        return path
      }
    }
    throw HandlerFailure(
      "handler-unusable", "its artifact \(name) has no variant for this Mac (\(triple))")
  }
}
