import Testing
import WineKit

@testable import WineHostKit

/// @see Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Event times"
@Suite struct ClockTests {
  @Test func withHostEventTimeAnEventsTimestampIsSentAsItIs() {
    let clock = WineHostClock(features: [.appEmbedded, .hostEventTime])
    #expect(clock.hostEventTime)
    #expect(clock.time(forTimestamp: 1234.5) == 1234.5)
  }

  @Test func withoutItTheTimeIsMovedOntoTheClockThatGoesOnThroughSleep() {
    let clock = WineHostClock(features: [.appEmbedded])
    #expect(!clock.hostEventTime)
    let slept = WineHostClock.sleptSoFar()
    #expect(slept >= 0)
    let sent = clock.time(forTimestamp: 100)
    // The Mac may sleep between the two reads only by a hair here.
    #expect(abs(sent - (100 + slept)) < 0.5)
  }
}
