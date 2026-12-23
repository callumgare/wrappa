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
  /// may read (docs/extensions/protocol/needs.md § "The planning sandbox").
  package var reads: [URL]
  /// What of `reads` is its own: itself, its interpreter's installation and the libraries
  /// they load, but not what the build may read. An execute step's sandbox allows only
  /// these and its needs (docs/extensions/executable-handlers.md § "What it may reach").
  package var own: [URL]
  /// Links met on the way to it or its interpreter, allowed exactly as they are.
  package var exact: [URL]
  /// The folders its `PATH` starts with: where its interpreter was found by `env`.
  package var pathFolders: [String]
  /// `sha256:<hex>` of the one file that runs, as it was read: checked again each time a
  /// process of it starts, so an unpinned one changed since doesn't run
  /// (docs/extensions/executable-handlers.md § "Registering one"). Nil for one given
  /// straight (in tests, and a launch's copy in the app).
  package var runs: String?
  /// A core module's handlers, served in-process, not a program: `program` then names
  /// nothing on disk (docs/extensions/executable-handlers.md § "Registering one").
  package var core: CoreHandlerSet?

  package init(
    program: URL, shown: String, checksum: String?, reads: [URL], exact: [URL] = [],
    pathFolders: [String] = []
  ) {
    self.program = program
    self.shown = shown
    self.checksum = checksum
    self.reads = reads
    self.own = reads
    self.exact = exact
    self.pathFolders = pathFolders
  }

  /// The same, asked with a file its planning sandbox reads besides: an unpacker's `match`
  /// reads the archive it's given, wherever that is (a file pinned only by its checksum,
  /// one in a step's temporary folder).
  /// docs/extensions/protocol/needs.md § "The planning sandbox"
  package func reading(_ file: URL) -> HandlerImplementation {
    var implementation = self
    implementation.reads.append(file)
    return implementation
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

extension HandlerImplementation {
  /// A core module's `REGISTER` names the module's own folder, `./Handlers/`, compiled
  /// into wrappa: nothing is read. Nil when the registering file isn't a core module's.
  /// docs/extensions/executable-handlers.md § "Registering one".
  private static func coreHandlers(
    path: String, checksum: String?, folder: URL, core: [CoreHandlerSet]
  ) throws(HandlerFailure) -> HandlerImplementation? {
    guard let set = CoreModuleText.module(in: folder, of: core) else { return nil }
    let plain = path.hasSuffix("/") ? path : path + "/"
    guard plain == CoreModuleText.handlersPath, checksum == nil else {
      throw HandlerFailure(
        "handler-unusable",
        "the core module \(set.module) registers its handlers at "
          + "\(CoreModuleText.handlersPath), with no --checksum: \(path) isn't one of its")
    }
    return .core(set)
  }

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
    searchPath: [String], copies: HandlerCopies? = nil, core: [CoreHandlerSet] = []
  ) throws(HandlerFailure) -> HandlerImplementation {
    if let found = try coreHandlers(path: path, checksum: checksum, folder: folder, core: core) {
      return found
    }
    let shown = HostPath.full(path, folder: folder)
    var full = URL(fileURLWithPath: shown)
    // Not allowed is said the same whether or not it's there.
    if checksum == nil && !access.allows(full) {
      throw HandlerFailure(
        "path-not-allowed",
        "the handler \(shown) is outside the app, and nothing allows reading it: allow it or "
          + "its folder (--allow-path), or pin it with --checksum")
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
    var own: [URL] = []
    if isFolder.boolValue {
      program = try bundleProgram(full, shown: shown, arch: arch)
      own.append(full)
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
    own.append(program)
    var implementation = HandlerImplementation(
      program: program, shown: shown, checksum: found.description, reads: reads + own)
    implementation.own = own
    if isFolder.boolValue {
      do {
        implementation.runs = try Checksum.ofSynchronously(program).description
      } catch {
        throw HandlerFailure("file-missing", "the handler \(shown) can't be read: \(error)")
      }
    } else {
      implementation.runs = found.description
    }
    if let resolved {
      let allowed = resolved.allowed
      implementation.reads += allowed.paths.map { URL(fileURLWithPath: $0) }
      // docs/extensions/executable-handlers.md § "What it may reach" - its own file, the libraries it
      // loads and its interpreter's installation, but not the folder it's in: what's
      // beside a handler is the build's to allow, not its own.
      var own = [resolved.path] + resolved.libraries.map(\.path)
      if case .program(let interpreter) = resolved.interpreter {
        own += interpreter.allowed.paths
      }
      implementation.own += own.map { URL(fileURLWithPath: $0) }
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
