import Foundation
import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
let pendingFixtures: [String] = ["plan/plan-json-", "build/events-", "stores/store-events-"]

/// Cases whose build events aren't checked against wrappa-events/1's JSON Schema yet, by
/// the same prefixes: those written before the builder's events were reworked, until
/// their `events.json` are moved to it (the build-output plan's M4b). The cases written
/// for the schema (`eventsSchemaCases`) are always checked.
let eventsSchemaPending: [String] = ["build/", "stores/"]

/// Cases whose every build event is checked against wrappa-events/1's JSON Schema
/// whatever `eventsSchemaPending` says.
let eventsSchemaCases: [String] = ["build/events-", "stores/store-events-"]

/// Whether a name is one of these prefixes', or its `<area>/<name>` is.
private func matches(_ fixture: FixtureCase, _ prefixes: [String]) -> Bool {
  prefixes.contains {
    fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
  }
}

/// Whether a case's build events are each checked against wrappa-events/1's JSON Schema
/// (docs/swift-api.md § "The builder's events").
func checksEventsSchema(_ fixture: FixtureCase) -> Bool {
  matches(fixture, eventsSchemaCases) || !matches(fixture, eventsSchemaPending)
}

/// The cases in an area that the code is expected to pass now.
/// `WRAPPA_TEST_FIXTURES`, a comma-separated list of name prefixes, runs only the cases it
/// names: for working on a few cases at a time.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  let only = ProcessInfo.processInfo.environment["WRAPPA_TEST_FIXTURES"]?
    .split(separator: ",").map(String.init)
  return try FixtureCase.all(in: area).filter { fixture in
    !matches(fixture, pendingFixtures)
      && (only.map { $0.contains { fixture.name.hasPrefix($0) } } ?? true)
  }
}
