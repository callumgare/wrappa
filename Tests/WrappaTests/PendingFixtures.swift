import Foundation
import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
///
/// M5c (code instructions, built and launched): its `build/code-build-*` and
/// `launch/code-launch-*` cases, and `Tests/WrappaTests/CodeInstructionBuildTests.swift`
/// (a build cancelled while a handler works), compiled only with
/// `-Xswiftc -DM5C_PENDING` until then. The runner's side of them is built already: the
/// test handler's rules scripts and a rule's `do`, the build and sequence runners placing
/// and checking handlers, a failure's `step` in `error.json`, and the launch runner's
/// `server`, `requests.json` and `$HANDLER`. M5c must also build what the launch cases
/// assume of a debug launcher: `WRAPPA_TEST_SHARED_DOWNLOADS`, the Mac's download cache in
/// place of `/Library/Caches/wrappa/downloads`, which the launch runner always sets, so a
/// launch never reaches the real one (Tests/Fixtures/README.md, under "`launch/`").
let pendingFixtures: [String] = [
  "launch/code-launch-"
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
