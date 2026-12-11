import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// An execute step's work failed: its handler's `error`, what it asked that wasn't
/// allowed, or a call it never made.
/// What a handler is told of it is its own: less, where wrappa's text holds what it may
/// not learn (a file's hash).
package struct ExecuteFailed: AnsweredToHandler, Sendable, CustomStringConvertible {
  package var description: String
  private var told: String?

  package init(_ description: String) {
    self.description = description
  }

  package init(_ description: String, forHandler: String) {
    self.description = description
    told = forHandler
  }

  /// Another error's failure, after a prefix, both its texts kept.
  package init(_ prefix: String, _ error: any Error) {
    description = prefix + "\(error)"
    told = prefix + toldToHandler(error)
  }

  package var forHandler: String { told ?? description }
}

/// One execute step's work: a fresh process of its handler, under `sandbox` (none at
/// launch), sent `execute` with its input, tree, temporary folder and needs as granted,
/// its own requests answered by `responder` meanwhile; ended once it answers, and when
/// the step is cancelled (docs/extensions/extension-protocol.md § "Processes").
/// What an execute step's `execute` request sends: the instruction's name, the phase, the
/// planned input, the tree and temporary folder, and what its needs granted.
package struct ExecuteRequest: Sendable {
  package var name: String
  package var phase: ProtocolPhase
  package var input: JSONValue
  package var tree: URL
  package var temp: URL
  package var granted: JSONValue
  /// Who's asked: an instruction's `execute`, an unpacker's, or a path scheme's
  /// `download`, sent its `path` instead of an input and a tree
  /// (docs/extensions/extension-protocol.md § "The actions").
  package var provider: Provider = .instruction
  package var action = "execute"
  package var path: String?
  /// What a request other than `execute` sends instead: a runner's `stop`, its `input`
  /// and `pid` (docs/extensions/extension-protocol.md § "Stopping a started process").
  package var sent: [String: JSONValue]?
  /// A launch's command runner's `context`: what's alive as the request is sent
  /// (docs/extensions/extension-protocol.md § "The actions" - `alive`).
  package var context: JSONValue?
  /// A command runner's work for a build's `RUN` given `--timeout`: the seconds its step
  /// has left as it's asked (docs/extensions/extension-protocol.md § "Running a command").
  package var timeLeft: Double?

  package init(
    name: String, phase: ProtocolPhase, input: JSONValue, tree: URL, temp: URL,
    granted: JSONValue
  ) {
    (self.name, self.phase, self.input) = (name, phase, input)
    (self.tree, self.temp, self.granted) = (tree, temp, granted)
  }

  /// What the request sends besides its action.
  var properties: [String: JSONValue] {
    if let sent { return sent }
    if let path {
      return [
        "path": .string(path), "temp": .string(ExecuteWork.plain(temp)), "granted": granted,
      ]
    }
    var properties: [String: JSONValue] = [
      "input": input, "tree": .string(ExecuteWork.plain(tree)),
      "temp": .string(ExecuteWork.plain(temp)), "granted": granted,
    ]
    if let context { properties["context"] = context }
    if let timeLeft { properties["time-left"] = .number(timeLeft) }
    return properties
  }
}

/// What an execute step's work tells wrappa of its process, as it goes: each nil where its
/// step has no process, or isn't a runner's for a `RUN`.
package struct ProcessHooks: Sendable {
  /// It started its program: its path and pid. Why the pid can't be its program (it
  /// isn't a process its work started), or nil once it's taken.
  package var started: (@Sendable (String, pid_t) async -> String?)?
  /// The process is ready.
  package var ready: (@Sendable () async -> Void)?
  /// Programs that belong to a started process, by its place among those alive: why
  /// they can't be handed over, or nil once they are.
  package var belongsTo: (@Sendable ([pid_t], Int) async -> String?)?

  package init(
    started: (@Sendable (String, pid_t) async -> String?)? = nil,
    ready: (@Sendable () async -> Void)? = nil,
    belongsTo: (@Sendable ([pid_t], Int) async -> String?)? = nil
  ) {
    self.started = started
    self.ready = ready
    self.belongsTo = belongsTo
  }
}
