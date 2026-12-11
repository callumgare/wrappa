import Foundation
import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
let pendingFixtures: [String] = [
  // M6a: REGISTER KIND and a module's kinds, and $ref in a signature's schema.
  "kinds-", "code-plan-signature-kind-ref", "code-plan-error-signature-kind-ref",
  // M6a: a PARAM of a handle's kind, and returned handles.
  "flow-error-handle-params", "flow-plan-returned-handles", "flow-plan-handle-params",
  "flow-plan-launch-returned-handles", "flow-launch-returned-process",
]

/// The cases in an area that the code is expected to pass now.
/// `WRAPPA_TEST_FIXTURES`, a comma-separated list of name prefixes, runs only the cases it
/// names: for working on a few cases at a time.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  let only = ProcessInfo.processInfo.environment["WRAPPA_TEST_FIXTURES"]?
    .split(separator: ",").map(String.init)
  return try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    } && (only.map { $0.contains { fixture.name.hasPrefix($0) } } ?? true)
  }
}
