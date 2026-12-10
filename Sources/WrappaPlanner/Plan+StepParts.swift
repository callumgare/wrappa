import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A code instruction's program, as the app holds it: in `Resources/wrappa/handlers/`, in a
/// folder named by its SHA-256 (docs/building/planning.md § "Its schema").
public struct PlannedHandler: Sendable, Hashable {
  /// Its path in the app, from `Contents/`.
  public var program: String
  /// Its SHA-256, in hex.
  public var sha256: String

  public init(program: String, sha256: String) {
    self.program = program
    self.sha256 = sha256
  }

  var json: JSONValue { ["program": .string(program), "sha256": .string(sha256)] }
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
