import Foundation
import WrappaExtensionKit

/// What a code instruction's use sends its handler: its options and arguments, a value
/// only the launch knows marked `{"unknown": "<source text>"}`, each such text's
/// expression, and whether it's run as a process; and the same as its node in the plan
/// shows them.
struct CodeUseValues {
  var options: [JSONValue] = []
  var arguments: [JSONValue] = []
  var shownOptions: [PlannedStatement.Option] = []
  var shownArguments: [JSONValue] = []
  var unknowns: [String: JSONValue] = [:]
  var process = false
  /// The SHA-256 of each path scheme's program that resolved one of its paths.
  var resolvedBy: [String] = []
  /// The unknowns given where a path's kind is taken, by their source text: checked for
  /// a scheme when the launch reaches them.
  var pathUnknowns: Set<String> = []
}

/// The instructions a code instruction's step or call may be, besides custom instructions
/// in its scope (docs/extensions/executable-handlers.md § "What it may call").
let codeStepInstructions: Set<String> = [
  "ADD", "RUN", "EDIT", "START", "STOP", "WAIT", "MOUNT", "UNMOUNT", "TRIGGER", "APP",
]
