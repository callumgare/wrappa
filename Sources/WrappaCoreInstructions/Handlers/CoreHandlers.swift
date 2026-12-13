import Foundation
import WrappaExtensionKit

/// A core module's handlers, compiled into wrappa: the module, the folder its `.wap` file
/// registers them at (`./Handlers/`), wrappa's revision of that folder, and the kit types
/// serving every registration there, told apart by provider and name as one program's
/// are (docs/extensions/executable-handlers.md § "Registering one" - a core module's;
/// docs/implementation-notes.md § "Core modules: generated Swift").
///
/// Two are the same handlers when their module, folder and revision are.
package struct CoreHandlerSet: Sendable, Hashable, CustomStringConvertible {
  package var module: String
  package var path: String
  package var revision: String
  package var handlers: [any WrappaHandler.Type]

  package init(
    module: String, path: String, revision: String, handlers: [any WrappaHandler.Type]
  ) {
    self.module = module
    self.path = path
    self.revision = revision
    self.handlers = handlers
  }

  /// The server answering their requests, in-process.
  package var server: HandlerServer {
    HandlerServer(handlers: handlers, revision: revision)
  }

  /// As messages name it: `./Handlers/ of the core module wine`.
  package var description: String { "\(path) of the core module \(module)" }

  package static func == (left: CoreHandlerSet, right: CoreHandlerSet) -> Bool {
    left.module == right.module && left.path == right.path && left.revision == right.revision
  }

  package func hash(into hasher: inout Hasher) {
    hasher.combine(module)
    hasher.combine(path)
    hasher.combine(revision)
  }
}

/// Every core module's handlers a program has, by module and folder: what the builder
/// serves `.core` handlers from, and what the launcher checks a plan's revision against
/// (docs/extensions/executable-handlers.md § "In a launch").
package struct CoreHandlerTable: Sendable {
  package var sets: [CoreHandlerSet]

  package init(_ sets: [CoreHandlerSet]) {
    self.sets = sets
  }

  /// A module's handlers at a folder, whatever their revision.
  package func set(module: String, path: String) -> CoreHandlerSet? {
    sets.first { $0.module == module.lowercased() && $0.path == path }
  }

  /// The table with only the modules named, in lower case.
  package func only(_ modules: Set<String>) -> CoreHandlerTable {
    CoreHandlerTable(sets.filter { modules.contains($0.module) })
  }
}

/// A core module as the planner reads it: its name, its `.wap` file's text, and its
/// handlers (docs/modules/overview.md § "Core modules").
package struct CoreModuleText: Sendable {
  /// Where a core module's `.wap` file registers its handlers
  /// (docs/extensions/executable-handlers.md § "Registering one").
  package static let handlersPath = "./Handlers/"

  package var name: String
  package var fileText: String
  package var handlers: CoreHandlerSet

  package init(name: String, fileText: String, handlers: CoreHandlerSet) {
    self.name = name
    self.fileText = fileText
    self.handlers = handlers
  }

  /// The folder its `.wap` file is read as being in: no folder of the Mac's, so nothing in
  /// it is read from the Mac, and a `REGISTER` in it is known to be the module's.
  package static func folder(of module: String) -> URL {
    URL(fileURLWithPath: "/wrappa-core-modules/\(module)", isDirectory: true)
  }

  /// Its `.wap` file, as it's read.
  package var url: URL {
    Self.folder(of: name).appending(path: "\(name).wap")
  }

  /// The core module whose `.wap` file is in `folder`, if it's one's.
  package static func module(in folder: URL, of sets: [CoreHandlerSet]) -> CoreHandlerSet? {
    let path = folder.standardizedFileURL.path(percentEncoded: false)
    let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
    return sets.first {
      Self.folder(of: $0.module).standardizedFileURL.path(percentEncoded: false)
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        == trimmed.trimmingCharacters(
          in: CharacterSet(charactersIn: "/"))
    }
  }
}

extension HandlerImplementation {
  /// A core module's handlers, served in-process: nothing to read, hash or sandbox for
  /// asking (docs/extensions/executable-handlers.md § "Registering one" - a core module's).
  package static func core(_ set: CoreHandlerSet) -> HandlerImplementation {
    var implementation = HandlerImplementation(
      program: URL(fileURLWithPath: "/wrappa-core-modules/\(set.module)")
        .appending(path: set.path),
      shown: set.description, checksum: nil, reads: [])
    implementation.core = set
    return implementation
  }
}
