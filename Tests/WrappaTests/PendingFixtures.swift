import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands. None is pending now.
let pendingFixtures: [String] = []

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
