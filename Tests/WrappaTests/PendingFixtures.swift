import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
let pendingFixtures: [String] = [
  // M4d: a LAUNCH block's steps run, reading a store.
  "stores/store-launch-module-store-by-name", "stores/store-launch-seeded-by-block-step",
  // M4d: a LAUNCH block's steps run in order: control flow, TRY and ${error.…}, the
  // programs check, RUN at launch; and a launch RUN's planned `programs`.
  "launch/block-", "build/flow-launch-block-recorded", "plan/launch-run-programs",
]

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
