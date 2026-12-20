import Foundation
import Testing
import WrappaExtensionKit

/// The golden event streams (`Golden/<scenario>.events.jsonl`, one event a line), each a
/// whole build of docs/building/planning.md § "An example" as `wrappa build --reporter json`
/// prints it. They stand in for the builder's until the table is drawn from real builds, so
/// each must be what the spec says a build reports: every event fits the events' JSON
/// Schema, and the stream keeps the rules a schema can't state (`EventStreamCheck`).
/// @see docs/swift-api.md § "The builder's events"
@Suite struct GoldenEventsTests {
  static let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "Golden", directoryHint: .isDirectory)

  /// Every stream; a folder that can't be read fails, rather than giving no cases.
  static var streams: [String] {
    get throws {
      try FileManager.default.contentsOfDirectory(atPath: golden.path(percentEncoded: false))
        .filter { $0.hasSuffix(".events.jsonl") }.sorted()
    }
  }

  static func events(_ name: String) throws -> [JSONValue] {
    try String(contentsOf: golden.appending(path: name), encoding: .utf8)
      .split(separator: "\n").map { try JSONValue(json: String($0)) }
  }

  @Test func theStreamsAreFound() throws {
    #expect(try Self.streams.count >= 21)
  }

  /// @see docs/swift-api.md § "The builder's events" - every event fits its JSON Schema
  /// @see docs/wrapp/types.md § "The JSON form" - the subset is strict
  @Test func theSchemaKeepsToWrappasSubsetOfJSONSchema() throws {
    let schema = try EventsSchema.load()
    for name in schema.defs.keys.sorted() {
      #expect(schema.schema(named: name).unsupportedKeyword == nil, "\(name)")
    }
    // The top level names each event's, whose kind is its name.
    #expect(Set(schema.kinds).count == schema.kinds.count)
    for kind in schema.kinds {
      #expect(schema.defs[kind]?["properties"]?["kind"]?["enum"] == [.string(kind)], "\(kind)")
    }
    #expect(schema.kinds.first == "build-started" && schema.kinds.last == "build-finished")
  }

  /// The published schema is open: a reader ignores a field it doesn't know, so no object in
  /// it refuses one; the tests close it.
  /// @see docs/swift-api.md § "The builder's events" - the list grows
  @Test func thePublishedSchemaIsOpen() throws {
    let text = try String(contentsOf: EventsSchema.file, encoding: .utf8)
    #expect(!text.contains("additionalProperties"))
    let open = try EventsSchema.load(strict: false)
    let event: JSONValue = [
      "kind": "output", "build": "b", "time": "2026-12-19T10:42:00.000+11:00", "run": 22,
      "stream": "stdout", "line": "patching file sky.dnr", "colour": "red",
    ]
    #expect(open.problem(with: event) == nil)
    #expect(try EventsSchema.load().problem(with: event) != nil)
  }

  /// The schema refuses what the spec rules out: a field that doesn't apply given as `null`,
  /// a field the kind doesn't have, a missing one, and a kind wrappa-events/1 doesn't hold.
  /// @see docs/swift-api.md § "The builder's events" - a field that doesn't apply is absent
  @Test func theSchemaRefusesWhatTheSpecRulesOut() throws {
    let schema = try EventsSchema.load()
    let base: [String: JSONValue] = [
      "kind": "output", "build": "b", "time": "2026-12-19T10:42:00.000+11:00", "run": 22,
      "stream": "stdout", "line": "patching file sky.dnr",
    ]
    #expect(schema.problem(with: .object(base)) == nil)
    #expect(schema.problem(with: .object(base.merging(["process": nil]) { $1 })) != nil)
    #expect(schema.problem(with: .object(base.merging(["url": "x"]) { $1 })) != nil)
    #expect(schema.problem(with: .object(base.filter { $0.key != "line" })) != nil)
    #expect(schema.problem(with: .object(base.merging(["time": "10:42"]) { $1 })) != nil)
    #expect(schema.problem(with: .object(base.merging(["kind": "installed"]) { $1 })) != nil)
  }

  /// @see docs/swift-api.md § "The builder's events" - every event fits its JSON Schema
  @Test(arguments: try streams)
  func everyEventFitsTheSchema(name: String) throws {
    let schema = try EventsSchema.load()
    for (index, event) in try Self.events(name).enumerated() {
      if let problem = schema.problem(with: event) {
        Issue.record("line \(index + 1): \(problem)")
      }
    }
  }

  /// @see docs/swift-api.md § "Runs reached and ended"
  /// @see docs/swift-api.md § "Every run is in the plan"
  /// @see docs/swift-api.md § "Every start has its finish"
  /// @see docs/swift-api.md § "An error"
  /// @see docs/swift-api.md § "Triggers"
  @Test(arguments: try streams)
  func theStreamIsOneBuildCoherentWithItsPlan(name: String) throws {
    for problem in EventStreamCheck.problems(of: try Self.events(name)) {
      Issue.record("\(problem)")
    }
  }

  /// The check finds what it's for: a stream with a restored step ended twice, so miscounted,
  /// and a download never finished.
  @Test func theCheckFindsAStreamThatBreaksTheRules() throws {
    var events = try Self.events("icon-changed.events.jsonl")
    let ended = try #require(events.firstIndex { $0["outcome"] == "restored" })
    events.insert(events[ended], at: ended)
    let download = [
      "kind": "download-started", "build": events[0]["build"]!, "run": 16, "url": "x",
    ]
    events.insert(.object(download.merging(["time": events[ended]["time"]!]) { $1 }), at: ended)
    let problems = EventStreamCheck.problems(of: events)
    #expect(problems.contains { $0.contains("ends, but") })
    #expect(problems.contains { $0.contains("never finished") })
    #expect(problems.contains { $0.contains("steps.restored") })
  }

  /// Each rule tying events together finds a stream that breaks it: one change at a time to
  /// a golden stream, and the problem it makes.
  /// @see docs/swift-api.md § "Runs reached and ended"
  /// @see docs/swift-api.md § "Why a step ran"
  /// @see docs/swift-api.md § "Triggers"
  @Test(arguments: [
    // A block's outcome is its runs'.
    BrokenRule(
      "icon-changed", "statement-ended", 17, "outcome", JSONValue.string("restored"), "not ran"),
    // Nothing after a step that ran in its chain is unchanged.
    BrokenRule(
      "icon-changed", "statement-reached", 19, "unchanged", true, "after a step of its chain ran"),
    // A reason has its kind's fields, and a stage one reason.
    BrokenRule(
      "icon-changed", "statement-reached", 18, "cache-miss-reason", ["kind": "from"],
      "a from reason"),
    BrokenRule(
      "icon-changed", "statement-reached", 21, "cache-miss-reason", ["kind": "new"],
      "a second reason"),
    // A trigger's cause is one shape.
    BrokenRule(
      "triggers", "signal-triggered", 23, "by", ["trigger": 32, "set": 3], "not one of its shapes"),
    // A restored step takes no time.
    BrokenRule("nothing-changed", "statement-ended", 16, "duration", 1, "took time"),
    // A download from the cache has no progress, and a failed one no size.
    BrokenRule("wait", "download-finished", 14, "from-cache", true, "with progress"),
    BrokenRule("download-fails", "download-finished", 16, "size", 1, "a size for a download"),
    // A layer kept later is on a run that has ended.
    BrokenRule("triggers", "layer-keeping-started", 40, "after", 36, "isn't a step that ran"),
  ])
  func theCheckFindsAStreamThatBreaksARule(_ rule: BrokenRule) throws {
    var events = try Self.events("\(rule.stream).events.jsonl")
    let index = try #require(
      events.firstIndex {
        $0["kind"]?.stringValue == rule.kind && $0["run"]?.intValue == rule.run
      })
    var event = try #require(events[index].objectValue)
    event[rule.field] = rule.value
    events[index] = .object(event)
    #expect(EventStreamCheck.problems(of: try Self.events("\(rule.stream).events.jsonl")).isEmpty)
    let problems = EventStreamCheck.problems(of: events)
    #expect(problems.contains { $0.contains(rule.problem) }, "\(problems)")
  }

  /// A started process with no process-ended is found too.
  /// @see docs/swift-api.md § "Runs reached and ended" - every started process has one
  @Test func theCheckFindsAProcessThatNeverEnded() throws {
    let events = try Self.events("triggers.events.jsonl").filter { $0["kind"] != "process-ended" }
    #expect(EventStreamCheck.problems(of: events).contains { $0.contains("never ended") })
  }

  /// The examples in docs/swift-api.md § "The builder's events", each `json` and `jsonl`
  /// block's: an event fits its kind's schema (its `build` and `time`, left out there, put
  /// back), and an error the schema's `error`.
  /// @see docs/swift-api.md § "Examples"
  /// @see docs/swift-api.md § "An error"
  @Test func theDocsExamplesFitTheSchema() throws {
    let schema = try EventsSchema.load()
    let examples = try Self.docExamples()
    #expect(examples.count > 30)
    for example in examples {
      guard var event = example.objectValue, event["kind"] != nil else {
        if let problem = schema.schema(named: "error").problem(with: example) {
          Issue.record("\(problem)")
        }
        continue
      }
      event["build"] = event["build"] ?? "6f1c2e0a-8d4b-4c1e-9a7f-2b3c4d5e6f70"
      event["time"] = event["time"] ?? "2026-12-19T10:42:00.000+11:00"
      if let problem = schema.problem(with: .object(event)) { Issue.record("\(problem)") }
    }
  }

  /// Each value in a `json` block, or on a line of a `jsonl` block, of the section.
  static func docExamples() throws -> [JSONValue] {
    let text = try String(
      contentsOf: EventsSchema.repo.appending(path: "docs/swift-api.md"), encoding: .utf8)
    guard let start = text.range(of: "\n### The builder's events\n"),
      let end = text.range(of: "\n## ", range: start.upperBound..<text.endIndex)
    else { throw EventsSchema.Malformed(description: "no § \"The builder's events\"") }
    let section = text[start.upperBound..<end.lowerBound]
    var values: [JSONValue] = []
    var block: (lines: [Substring], eachLine: Bool)?
    for line in section.split(separator: "\n", omittingEmptySubsequences: false) {
      guard let open = block else {
        if line == "```json" || line == "```jsonl" { block = ([], line == "```jsonl") }
        continue
      }
      guard line == "```" else {
        block?.lines.append(line)
        continue
      }
      if open.eachLine {
        values += try open.lines.filter { !$0.isEmpty }.map { try JSONValue(json: String($0)) }
      } else {
        values.append(try JSONValue(json: open.lines.joined(separator: "\n")))
      }
      block = nil
    }
    return values
  }
}

/// A golden stream broken in one field: its event, by kind and run, the field's new value, and
/// what the check should then say.
struct BrokenRule: Sendable, CustomTestStringConvertible {
  let stream: String
  let kind: String
  let run: Int
  let field: String
  let value: JSONValue
  let problem: String

  init(
    _ stream: String, _ kind: String, _ run: Int, _ field: String, _ value: JSONValue,
    _ problem: String
  ) {
    self.stream = stream
    self.kind = kind
    self.run = run
    self.field = field
    self.value = value
    self.problem = problem
  }

  var testDescription: String { "\(stream): \(kind) \(run)'s \(field), \(problem)" }
}
