import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A path scheme visible where a launch's path is read from a value known only when
/// reached, as the launcher resolves that path through it: its name and short form, and
/// its `--match` and `--to`, its program, or its block, which can't resolve
/// (docs/extensions/extension-protocol.md § "At launch").
package struct PlannedPathScheme: Sendable, Hashable {
  var scheme: String
  var by: String
  var short: String?
  var match: String?
  var to: String?
  var separator: String?
  /// Its program, as the app holds it; nil for a declarative scheme or a block.
  var handler: PlannedHandler?
  /// What its `resolve` is sent as its context, as the plan would send it here.
  var context: JSONValue?

  /// As `launch.json` holds it, newest first among a node's `path-schemes`
  /// (docs/building/planning.md § "A launch's nodes").
  var json: JSONValue {
    var json: [String: JSONValue] = [
      "scheme": .string(scheme), "by": .string(by),
      "short": short.map(JSONValue.string) ?? .null,
    ]
    if let match, let to {
      json["match"] = .string(match)
      json["to"] = .string(to)
      json["separator"] = separator.map(JSONValue.string) ?? .null
    } else if let handler {
      json["handler"] = handler.json
      json["context"] = context ?? [:]
    } else {
      json["block"] = true
    }
    return .object(json)
  }
}

extension Planning {
  /// The path schemes visible here, newest first, for the launcher to resolve a path only a
  /// launch knows through, as the plan resolves one it knows
  /// (docs/extensions/extension-protocol.md § "At launch").
  func launchPathSchemes() -> [PlannedPathScheme] {
    visibleRegistrations(.pathScheme).map { registration in
      PlannedPathScheme(
        scheme: registration.scheme!, by: registration.by,
        short: registration.short?.pattern, match: registration.match?.pattern,
        to: registration.to, separator: registration.separator,
        handler: registration.implementation.map(Self.plannedHandler),
        context: registration.implementation == nil
          ? nil : .object(resolveContext(registration)))
    }
  }
}
