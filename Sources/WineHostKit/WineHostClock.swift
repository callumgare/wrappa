import Darwin
import WineKit

/// The clock an event's time is sent on (`wmh_event.time`).
///
/// A Wine with `host-event-time` takes times on `-[NSEvent timestamp]`'s clock, which stops
/// while the Mac sleeps, and turns them into its ticks itself. One without it takes the
/// time as its ticks' own, which go on through sleep: the host then sends each event's time
/// on that clock, working the difference out for each event, so a sleep while a program runs
/// is covered too. Sent as they are, every event would reach the program as old as the
/// Mac's sleeps since it started.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own" - event times
public struct WineHostClock: Sendable, Equatable {
  /// Whether the Wine turns `-[NSEvent timestamp]`'s clock into ticks itself.
  public var hostEventTime: Bool

  /// The clock for a version with `features`.
  public init(features: Set<WineFeature>) {
    hostEventTime = features.contains(.hostEventTime)
  }

  /// The clock, said outright.
  public init(hostEventTime: Bool) {
    self.hostEventTime = hostEventTime
  }

  /// The time to send for an event whose `-[NSEvent timestamp]` is `timestamp`.
  public func time(forTimestamp timestamp: Double) -> Double {
    hostEventTime ? timestamp : timestamp + Self.sleptSoFar()
  }

  /// How long the Mac has slept since it started: the clock that goes on through sleep
  /// less the one that doesn't, in seconds.
  public static func sleptSoFar() -> Double {
    let continuous = mach_continuous_time()
    let absolute = mach_absolute_time()
    return seconds(continuous > absolute ? continuous - absolute : 0)
  }

  /// `-[NSEvent timestamp]`'s clock now, in seconds.
  public static func uptimeNow() -> Double { seconds(mach_absolute_time()) }

  static func seconds(_ ticks: UInt64) -> Double {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return Double(ticks) * Double(base.numer) / Double(base.denom) / 1_000_000_000
  }
}
