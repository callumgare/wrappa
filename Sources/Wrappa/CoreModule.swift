import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// A core module a program using wrappa includes, given in `Configuration.coreModules`:
/// `Wine.self`, from the product `WrappaWine` (docs/swift-api.md § "Configuring"). Each is
/// written by `Scripts/rebuild-core-modules` from the module's `.wap` file and handlers
/// (docs/implementation-notes.md § "Core modules: generated Swift"). Sendable, so its metatype
/// may sit in a `Configuration` or a global, and cross to a build's tasks.
public protocol CoreModule: Sendable {
  /// What wrappa reads of it.
  static var source: CoreModuleSource { get }
}

/// A core module as wrappa reads it: its name, its `.wap` file, its handlers and their
/// revision, and the core modules it uses, which it brings
/// (docs/modules/overview.md § "Core modules").
public struct CoreModuleSource: Sendable {
  package let name: String
  package let fileText: String
  package let revision: String
  package let handlers: [any WrappaHandler.Type]
  package let uses: [any CoreModule.Type]

  package init(
    name: String, fileText: String, revision: String, handlers: [any WrappaHandler.Type],
    uses: [any CoreModule.Type]
  ) {
    self.name = name
    self.fileText = fileText
    self.revision = revision
    self.handlers = handlers
    self.uses = uses
  }

  /// Its handlers, as its `.wap` file registers them, at `./Handlers/`.
  package var handlerSet: CoreHandlerSet {
    CoreHandlerSet(
      module: name, path: CoreModuleText.handlersPath, revision: revision, handlers: handlers)
  }

  /// What the planner reads of it.
  package var text: CoreModuleText {
    CoreModuleText(name: name, fileText: fileText, handlers: handlerSet)
  }

  /// Why a core module can't be used: the program using wrappa doesn't include it
  /// (docs/modules/overview.md § "Core modules").
  package static func notIncluded(_ name: String) -> Problem {
    let file = name.contains("/") || name.lowercased().hasSuffix(".wap")
    return Problem(
      check: "unknown-module",
      message: "\(name) is a core module's name, and the program using wrappa doesn't include "
        + "a core module \(name)" + (file ? ": a module's file is written ./\(name)" : ""),
      location: nil)
  }

  /// The modules given and every one they bring, each once, by name, in lower case.
  package static func included(_ modules: [any CoreModule.Type]) -> [String: CoreModuleSource] {
    var found: [String: CoreModuleSource] = [:]
    var pending = modules
    while let module = pending.popLast() {
      let source = module.source
      guard found[source.name] == nil else { continue }
      found[source.name] = source
      pending += source.uses
    }
    return found
  }
}

extension Configuration {
  /// The core modules given, and those they bring, by name.
  package var includedCoreModules: [String: CoreModuleSource] {
    CoreModuleSource.included(coreModules)
  }
}
