import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
let pendingFixtures: [String] = [
  // M4a: the launcher's core, headless.
  "launch/argument-reads-platform", "launch/ended-before-window-exit-0", "launch/environment",
  "launch/exit-status-program", "launch/exit-status-signal", "launch/format-other-major",
  "launch/launch-json-no-launch", "launch/launch-json-unreadable", "launch/log-holds-output",
  "launch/log-keeps-newest-ten", "launch/program-missing-in-app",
  "launch/program-missing-on-the-mac", "launch/program-not-executable",
  "launch/quit-kills-what-ignores-sigterm", "launch/quit-reaches-daemon", "launch/quit-sighup",
  "launch/quit-sigint", "launch/quit-sigterm", "launch/waits-for-what-it-started",
  "launch/wrapp-settings-made", "plan/launch-program-path-reads-platform",
  "plan/launch-program-path-reads-state", "lint/launch-program-path-reads-platform",
]

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
