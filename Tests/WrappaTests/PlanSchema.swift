import Foundation
import WrappaExtensionKit
import WrappaTestSupport

/// The plan's JSON Schema, `docs/formats/wrappa-plan-1.schema.json`, checked with
/// `WrappaExtensionKit`'s `Schema`, as `EventsSchema` is. The published schema is open, as a
/// later wrappa may add fields; strict, each object it describes is closed, so a test finds
/// a field the spec doesn't have.
/// (See docs/formats/plan.md § "Its schema".)
struct PlanSchema: Sendable {
  /// The `$defs`, by name.
  let defs: [String: WrappaExtensionKit.JSONValue]

  /// The schema's file.
  static var file: URL { Repo.docs.appending(path: "formats/wrappa-plan-1.schema.json") }

  /// The schema, read from its file; strict, every object it describes closed.
  static func load(strict: Bool = true) throws -> PlanSchema {
    let document = try WrappaExtensionKit.JSONValue(json: String(contentsOf: file, encoding: .utf8))
    guard let defs = document["$defs"]?.objectValue, document["$ref"] == "#/$defs/plan" else {
      throw EventsSchema.Malformed(description: "the plan's schema has no $defs, or isn't a plan's")
    }
    return PlanSchema(defs: strict ? defs.mapValues(EventsSchema.closed) : defs)
  }

  /// Why a plan doesn't fit, or `nil` when it does.
  func problem(withPlan plan: WrappaExtensionKit.JSONValue) -> String? {
    problem(with: plan, as: "plan")
  }

  /// Why an app's `launch.json` doesn't fit, or `nil` when it does.
  func problem(withLaunchDocument launch: WrappaExtensionKit.JSONValue) -> String? {
    problem(with: launch, as: "launch-document")
  }

  func problem(with value: WrappaExtensionKit.JSONValue, as name: String) -> String? {
    Schema(json: ["$ref": .string("#/$defs/\(name)"), "$defs": .object(defs)]).problem(with: value)
  }
}
