import WrappaTestSupport

/// Cases written for a part that isn't built yet, by the prefix of their names, or of
/// `<area>/<name>`. Each is taken off as its part lands.
///
/// M5a's tests are written against the API the M5 plan names, which doesn't exist yet, so
/// they're inside `#if M5A_PENDING`: the `handlers/` runner
/// (Tests/WrappaTests/HandlerFixtureTests.swift), the transport's unit tests
/// (Tests/WrappaExecutorTests/HandlerProcessTests.swift), the messages'
/// (Tests/WrappaExtensionKitTests/HandlerMessageTests.swift), and the test handler's kit
/// types (Tests/WrappaTestHandlerTypes/KitTypes.swift) with its kit mode
/// (Tests/WrappaTestHandler/main.swift). Take the `#if` off as M5a lands, adjusting a call
/// to the API as built, never an expectation. The test handler's replay mode and the
/// `HandlerDriver` are already built, and checked by TestHandlerTests.
let pendingFixtures: [String] = [
  // M5a: the protocol, its transports, and the kit's core.
  "handlers/"
]

/// The cases in an area that the code is expected to pass now.
func readyFixtures(in area: String) throws -> [FixtureCase] {
  try FixtureCase.all(in: area).filter { fixture in
    !pendingFixtures.contains {
      fixture.name.hasPrefix($0) || "\(fixture.area)/\(fixture.name)".hasPrefix($0)
    }
  }
}
