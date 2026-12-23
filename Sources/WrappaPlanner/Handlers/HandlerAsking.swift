import WrappaCoreInstructions
import WrappaExtensionKit

/// What the planner asks an executable handler through: a `signature`, a `describe`, a
/// `resolve` (docs/extensions/executable-handlers.md § "When it's asked"). Given by
/// `Wrappa`, which runs the handler's processes, so the planner never depends on the
/// executor (docs/internals/handlers.md § "Two transports, one protocol").
///
/// It gives the handler's whole response; one with `error` throws, as do a handler that
/// can't be run or fails, each a ``HandlerFailure`` naming its check.
package protocol HandlerAsking: Sendable {
  func ask(
    _ implementation: HandlerImplementation, provider: Provider, action: String,
    phase: ProtocolPhase, name: String?, properties: [String: JSONValue]
  ) async throws -> JSONValue
}

extension JSONValue {
  /// An object with one field set.
  package func setting(_ key: String, _ value: JSONValue) -> JSONValue {
    var fields = objectValue ?? [:]
    fields[key] = value
    return .object(fields)
  }
}
