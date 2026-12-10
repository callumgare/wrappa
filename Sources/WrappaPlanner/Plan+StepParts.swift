import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A code instruction's program, as the app holds it: in `Resources/wrappa/handlers/`, in a
/// folder named by its SHA-256 (docs/building/planning.md § "Its schema").
public struct PlannedHandler: Sendable, Hashable {
  /// Its path in the app, from `Contents/`.
  public var program: String
  /// Its SHA-256, in hex: the file that runs, which the app's copy is named by.
  public var sha256: String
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

  var json: JSONValue { ["program": .string(program), "sha256": .string(sha256)] }

  /// Two are the same handler when the app holds the same copy, however it was read.
  public static func == (left: PlannedHandler, right: PlannedHandler) -> Bool {
    left.program == right.program && left.sha256 == right.sha256
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(program)
    hasher.combine(sha256)
  }
}

/// An execute step: the input its handler's `execute` is sent, what `wrappa plan` calls
/// it, what its work needs and the instructions it calls, each planned
/// (docs/extensions/extension-protocol.md § "Steps").
public struct PlannedExecute: Sendable, Hashable {
  public var input: JSONValue
  public var label: String?
  public var needs: JSONValue
  public var calls: [PlannedStep]
  /// Whether it's the process a use run as one runs.
  public var process: Bool
  /// For a `START`: whether its work sends `ready`.
  public var ready: Bool
  /// For a `START`: what its handler's `stop` is sent.
  public var stop: JSONValue?
  /// In a launch: each `{"unknown": "<source text>"}` its input holds, with the
  /// expression it stands for (docs/extensions/extension-protocol.md § "At launch").
  public var unknowns: [JSONValue]
  /// Each call as its `describe` declared it, which the handler's `call` is compared
  /// with, and how many of `calls`' nodes it was planned into
  /// (docs/extensions/extension-protocol.md § "`call`: running an instruction").
  public var declared: [DeclaredCall] = []
  /// The signals its use declared, which its work may trigger, by the handler's own
  /// names (docs/extensions/extension-protocol.md § "`trigger`: a code instruction's
  /// signal").
  public var signals: [String: CodeSignal] = [:]
  /// The name its instruction was registered under, which its `execute` request carries.
  public var name = ""

  public init(
    input: JSONValue, label: String?, needs: JSONValue, calls: [PlannedStep], process: Bool,
    ready: Bool, stop: JSONValue?, unknowns: [JSONValue]
  ) {
    self.input = input
    self.label = label
    self.needs = needs
    self.calls = calls
    self.process = process
    self.ready = ready
    self.stop = stop
    self.unknowns = unknowns
  }
}

/// A call as an execute step's `describe` declared it: its `instruction`, `options` and
/// `arguments`, as JSON, and how many nodes it was planned into (a custom instruction's
/// block may be several).
public struct DeclaredCall: Sendable, Hashable {
  public var call: JSONValue
  public var nodes: Int

  public init(call: JSONValue, nodes: Int) {
    self.call = call
    self.nodes = nodes
  }

  var json: JSONValue { call.setting("nodes", .number(Double(nodes))) }
}

/// A signal a code instruction's use declared: its name as the plan names it, which
/// declaration it is, and its data's schema.
public struct CodeSignal: Sendable, Hashable {
  public var name: String
  package var key: String
  public var schema: JSONValue

  package init(name: String, key: String, schema: JSONValue) {
    self.name = name
    self.key = key
    self.schema = schema
  }

  var json: JSONValue { ["name": .string(name), "schema": schema] }
}

/// A process or mount alive beside a step: its `AS` name, or nil for an unnamed one, and
/// where it was started or mounted.
public struct AliveEntry: Sendable, Hashable {
  public enum Kind: String, Sendable, Hashable {
    case process, mount
  }

  public var kind: Kind
  public var name: String?
  public var at: SourceLocation
  /// The custom instructions its line was expanded from.
  public var via: [String] = []
  /// Its `START`'s or `MOUNT`'s keyword, options and arguments, as planned: what a step
  /// beside it has in its key (docs/wrappfile/processes-and-mounts.md § "Layers").
  package var node: JSONValue = .null

  package init(
    kind: Kind, name: String?, at: SourceLocation, via: [String] = [], node: JSONValue = .null
  ) {
    self.kind = kind
    self.name = name
    self.at = at
    self.via = via
    self.node = node
  }
}

/// A branch of an `IF` or a `TRY` in a launch: its condition, tagged, or nil for an `ELSE`
/// or a `TRY`'s own body.
public struct PlannedBranch: Sendable, Hashable {
  public var condition: JSONValue?
  public var body: [PlannedStep]
}
