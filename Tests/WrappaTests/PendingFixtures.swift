import Foundation
import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
let pendingFixtures: [String] = []

/// Whether a name is one of these prefixes', or its `<area>/<name>` is.
private func matches(_ fixture: FixtureCase, _ prefixes: [String]) -> Bool {
  prefixes.contains {
    fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
  }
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
