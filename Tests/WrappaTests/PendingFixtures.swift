import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
///
/// M5b (code instructions, linted and planned): its `plan/code-plan-*`, `lint/code-lint-*`
/// and `fmt/` cases, and `Tests/WrappaTests/CodeInstructionTests.swift`, compiled only with
/// `-Xswiftc -DM5B_PENDING` until then. The runner's side of them (`HandlerUses`, the
/// rules mode of `wrappa-test-handler`) is built already.
let pendingFixtures: [String] = [
  "plan/code-plan-",
  "lint/code-lint-",
  "fmt/code-instruction-signature-read",
  "fmt/code-module-instruction-formatted",
]

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
