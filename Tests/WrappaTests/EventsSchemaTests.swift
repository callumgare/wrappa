import Foundation
import Testing

/// The schema the build fixtures' events are checked against reads, and tells a fitting
/// event from one that isn't.
/// @see docs/formats/events.md § "The builder's events" - every event fits its JSON Schema
@Suite struct EventsSchemaTests {
  @Test func anEventThatFitsHasNoProblem() throws {
    let schema = try EventsSchema.load()
    #expect(schema.kinds.contains("build-finished"))
    let event = """
      {"kind": "build-finished", "build": "b", "time": "2026-12-19T10:42:00.000+11:00",
       "outcome": "succeeded", "duration": 1.5,
       "steps": {"ran": 1, "restored": 0, "failed": 0, "cancelled": 0}}
      """
    #expect(schema.problem(withJSON: event) == nil)
  }

  /// Strict, it closes every object it describes, so a field the spec doesn't have is
  /// found; open, as published, it isn't.
  @Test func aFieldTheSpecDoesntHaveIsFoundWhenStrict() throws {
    let event = """
      {"kind": "build-finished", "build": "b", "time": "2026-12-19T10:42:00.000+11:00",
       "outcome": "succeeded", "duration": 1.5,
       "steps": {"ran": 1, "restored": 0, "failed": 0, "cancelled": 0}, "stage": "game"}
      """
    #expect(try EventsSchema.load().problem(withJSON: event) != nil)
    #expect(try EventsSchema.load(strict: false).problem(withJSON: event) == nil)
  }

  @Test func aKindItDoesntHaveIsAProblem() throws {
    let event = #"{"kind": "statement-started", "build": "b", "time": "t"}"#
    #expect(try EventsSchema.load().problem(withJSON: event) != nil)
  }
}
