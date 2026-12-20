import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A code instruction's program, as the app holds it: in `Resources/wrappa/handlers/`, in a
/// folder named by its SHA-256 (docs/building/planning.md § "A step's run").
public struct PlannedHandler: Sendable, Hashable {
  /// Its path in the app, from `Contents/`; empty for a core module's.
  public var program: String
  /// Its SHA-256, in hex: the file that runs, which the app's copy is named by; empty for
  /// a core module's.
  public var sha256: String
  /// A core module's handlers, compiled into wrappa, named by module, folder and
  /// revision: nothing is copied into the app (docs/extensions/executable-handlers.md
  /// § "In a launch").
  public var core: Core?

  /// A core module's handlers as a plan names them.
  public struct Core: Sendable, Hashable {
    public var module: String
    public var path: String
    public var revision: String

    public init(module: String, path: String, revision: String) {
      self.module = module
      self.path = path
      self.revision = revision
    }
  }

  /// A core module's handlers.
  package init(core: Core, implementation: HandlerImplementation?) {
    program = ""
    sha256 = ""
    self.core = core
    self.implementation = implementation
  }

  /// A handler as a plan's JSON names it: a program's copy, or a core module's handlers.
  package init(json: JSONValue) throws(PlannedHandlerUnreadable) {
    if let module = json["core"]?.stringValue {
      guard let path = json["path"]?.stringValue, let revision = json["revision"]?.stringValue
      else { throw PlannedHandlerUnreadable("a core module's handler names its path and revision") }
      self.init(core: Core(module: module, path: path, revision: revision), implementation: nil)
      return
    }
    guard let program = json["program"]?.stringValue, let sha256 = json["sha256"]?.stringValue
    else { throw PlannedHandlerUnreadable("a handler names its program and sha256") }
    self.init(program: program, sha256: sha256)
  }
  /// What runs it when the app is built: the implementation its `REGISTER` read. Nil in
  /// a plan read back from JSON, which names only the app's copy.
  package var implementation: HandlerImplementation?

  public init(program: String, sha256: String) {
    self.program = program
    self.sha256 = sha256
  }

  package init(program: String, sha256: String, implementation: HandlerImplementation?) {
    self.program = program
    self.sha256 = sha256
    self.implementation = implementation
  }

  package var json: JSONValue {
    if let core {
      return [
        "core": .string(core.module), "path": .string(core.path),
        "revision": .string(core.revision),
      ]
    }
    return ["program": .string(program), "sha256": .string(sha256)]
  }

  /// Two are the same handler when the app holds the same copy, however it was read.
  public static func == (left: PlannedHandler, right: PlannedHandler) -> Bool {
    left.program == right.program && left.sha256 == right.sha256 && left.core == right.core
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(program)
    hasher.combine(sha256)
    hasher.combine(core)
  }
}

/// Why a plan's handler can't be read.
package struct PlannedHandlerUnreadable: Error, Sendable {
  package var message: String

  init(_ message: String) {
    self.message = message
  }
}
