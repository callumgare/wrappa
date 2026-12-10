import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
///
/// M4c's `WrappaRuntimeTests` for a session's paths and `LaunchSessionFolder`
/// (Tests/WrappaRuntimeTests/LaunchSessionFolderTests.swift) are written against the API
/// the M4 plan names, which doesn't exist yet, so they're inside `#if M4C_PENDING`: take
/// the `#if` off as M4c lands, adjusting a call to the API as built, never an expectation.
let pendingFixtures: [String] = [
  // M4c: stores and locks at launch.
  "stores/store-launch-abandoned-session-swept", "stores/store-launch-declared-otherwise-refused",
  "stores/store-launch-index-gains-app", "stores/store-launch-kept-made-at-first-launch",
  "stores/store-launch-lock-waits-for-holder", "stores/store-launch-locks-in-key-order",
  "stores/store-launch-not-read-not-made", "stores/store-launch-session-store-made-then-gone",
  "stores/store-launch-wrapp-settings-beside-stores",
  "plan/store-plan-launch-false-app-store-only", "plan/store-plan-launch-marks-read-stores",
  "plan/launch-mount-type-not-at-launch", "lint/launch-mount-type-not-at-launch",
  // M4c and M4d: a LAUNCH block's steps run, reading a store.
  "stores/store-launch-module-store-by-name", "stores/store-launch-seeded-by-block-step",
]

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
