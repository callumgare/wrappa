import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
let pendingFixtures: [String] = [
  // M4e: processes, signals, ON and EDIT at launch: START, STOP, WAIT, what's alive at
  // the launch's end, ${process.…}, ON bodies beside the steps (and at a quit), a signal
  // armed by --monitor-process, --done-when and --fail-when, EDIT of a store's file.
  "launch/proc-", "launch/sig-", "launch/edit-",
  "stores/store-launch-store-path-made-and-locked",
  // M4e: the launch context's remaining keywords planned as nodes, launch.signals (G17),
  // stores[].launch for a store:// path, and EDIT's checks (G18).
  "plan/launch-proc-nodes", "plan/launch-signal-nodes", "plan/launch-signals-from-outside",
  "plan/launch-edit-node", "plan/launch-edit-writes-app", "plan/launch-store-path-marks-launch",
  "lint/launch-edit-writes-app", "lint/launch-edit-outside-stores",
  "lint/clean-launch-processes-signals",
]

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
