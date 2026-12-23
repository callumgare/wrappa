import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

/// The schema the fixtures' plans are checked against reads, tells a fitting plan from one
/// that isn't, and fits the docs' own plans.
/// @see docs/formats/plan.md § "Its schema"
@Suite struct PlanSchemaTests {
  static let empty: WrappaExtensionKit.JSONValue = [
    "format": "wrappa-plan/1", "wrappa": "0.4.0", "target": nil,
    "app": [
      "id": nil, "name": nil, "icon": nil, "executable": ["launcher": "r"], "entitlements": [],
    ],
    "inputs": [:], "stores": [], "signals": [], "files": [:], "statements": [], "run-order": [],
    "build-end": [], "space": ["volumes": [], "unknown": []], "launch": nil, "warnings": [],
  ]

  @Test func aPlanThatFitsHasNoProblem() throws {
    #expect(try PlanSchema.load().problem(withPlan: Self.empty) == nil)
  }

  /// Strict, a field the spec doesn't have is found; open, as published, it isn't. One
  /// that's missing, or another major's plan, is a problem either way.
  @Test func whatDoesntFitIsFound() throws {
    let strict = try PlanSchema.load()
    let open = try PlanSchema.load(strict: false)
    let added = Self.empty.setting("extra", 1)
    #expect(strict.problem(withPlan: added) != nil)
    #expect(open.problem(withPlan: added) == nil)
    var missing = try #require(Self.empty.objectValue)
    missing["run-order"] = nil
    #expect(open.problem(withPlan: .object(missing)) != nil)
    #expect(open.problem(withPlan: Self.empty.setting("format", "wrappa-plan/2")) != nil)
  }

  /// Every whole plan docs/formats/plan.md gives fits.
  @Test func theDocsPlansFit() throws {
    let text = try String(contentsOf: Repo.docs.appending(path: "formats/plan.md"), encoding: .utf8)
    let schema = try PlanSchema.load()
    var plans = 0
    for block in text.components(separatedBy: "```json\n").dropFirst() {
      let json = block.components(separatedBy: "\n```")[0]
      guard json.contains(#""format": "wrappa-plan/1""#) else { continue }
      plans += 1
      let plan = try WrappaExtensionKit.JSONValue(json: json)
      if let problem = schema.problem(withPlan: plan) { Issue.record("plan \(plans): \(problem)") }
    }
    #expect(plans == 2, "the page gives its top level and an example's whole plan")
  }

  /// A field or a listed value is in a format's schema and on its page, or in neither: each
  /// name the schema holds is on the page, in code or in an example.
  @Test(arguments: [
    ("formats/wrappa-plan-1.schema.json", "formats/plan.md"),
    ("building/wrappa-events-1.schema.json", "formats/events.md"),
  ])
  func everyFieldIsOnThePage(schema: String, page: String) throws {
    let text = try String(contentsOf: Repo.docs.appending(path: page), encoding: .utf8)
    let document = try WrappaExtensionKit.JSONValue(
      json: String(contentsOf: Repo.docs.appending(path: schema), encoding: .utf8))
    var missing: Set<String> = []
    func visit(_ schema: WrappaExtensionKit.JSONValue?) {
      guard let schema = schema?.objectValue else { return }
      for (name, property) in schema["properties"]?.objectValue ?? [:] {
        if !text.contains("`\(name)`") && !text.contains("\"\(name)\"") { missing.insert(name) }
        visit(property)
      }
      for value in schema["enum"]?.arrayValue ?? [] {
        if let name = value.stringValue, !text.contains(name) { missing.insert(name) }
      }
      visit(schema["items"])
      visit(schema["additionalProperties"])
    }
    let defs = try #require(document["$defs"]?.objectValue)
    for schema in defs.values { visit(schema) }
    #expect(missing.isEmpty, "\(schema) has what \(page) doesn't say: \(missing.sorted())")
  }
}
