import Foundation
import Testing

@testable import WrappaExecutor

/// A list of windows a test gives.
struct FakeWindows: WindowSource {
  var windows: [ScreenWindow]
  func onScreen() -> [ScreenWindow] { windows }
}

/// Counts how often each process is asked about.
final class MembershipAsked: @unchecked Sendable {
  private let lock = NSLock()
  private var asked: [pid_t] = []
  let members: Set<pid_t>

  init(members: Set<pid_t>) {
    self.members = members
  }

  var count: [pid_t: Int] {
    lock.withLock { asked.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
  }

  func isMember(_ pid: pid_t) -> Bool {
    lock.withLock { asked.append(pid) }
    return members.contains(pid)
  }
}

/// The launch's windows are its processes' ordinary windows, read from the window list.
///
/// @see docs/app-runtime.md § "The Dock" - a window counts once it's an ordinary window
/// owned by one of the launch's processes: its own, or that of a process it started
@Suite struct LaunchWindowsTests {
  /// Every process started at its pid's time, so later pids are newer.
  let started: @Sendable (pid_t) -> Double? = { Double($0) }

  @Test func onlyTheLaunchsOrdinaryWindowsCount() {
    let asked = MembershipAsked(members: [700, 701])
    var windows = LaunchWindows(
      source: FakeWindows(windows: [
        ScreenWindow(owner: 900), ScreenWindow(owner: 701, layer: 25), ScreenWindow(owner: 700),
        ScreenWindow(owner: 700, number: 2),
      ]), started: started)
    #expect(windows.owners(isMember: asked.isMember) == [700])
  }

  /// @see docs/app-runtime.md § "Launching" - exactly: a window counts once it's at least 2 points wide and 2 high, and not wholly transparent
  @Test func aHiddenOrTinyWindowDoesntCount() {
    let asked = MembershipAsked(members: [700, 701, 702, 703])
    var windows = LaunchWindows(
      source: FakeWindows(windows: [
        ScreenWindow(owner: 700, width: 1, height: 1),
        ScreenWindow(owner: 701, width: 640, height: 1),
        ScreenWindow(owner: 702, alpha: 0),
        ScreenWindow(owner: 703, width: 2, height: 2, alpha: 0.01),
      ]), started: started)
    #expect(windows.owners(isMember: asked.isMember) == [703])
  }

  /// docs/implementation-notes.md § "The launcher's windows" - the list is read every
  /// 100 ms, so each owner is worked out once, not at every read.
  @Test func eachOwnerIsAskedAboutOnce() {
    let asked = MembershipAsked(members: [700])
    var windows = LaunchWindows(
      source: FakeWindows(windows: [ScreenWindow(owner: 700), ScreenWindow(owner: 900)]),
      started: started)
    for _ in 0..<5 { _ = windows.owners(isMember: asked.isMember) }
    #expect(asked.count == [700: 1, 900: 1])
  }

  /// A pid taken by a new process is asked about again.
  @Test func aReusedPidIsAskedAboutAgain() {
    let asked = MembershipAsked(members: [700])
    let clock = StartTime()
    var windows = LaunchWindows(
      source: FakeWindows(windows: [ScreenWindow(owner: 700)]), started: { _ in clock.now })
    _ = windows.owners(isMember: asked.isMember)
    clock.now = 2
    _ = windows.owners(isMember: asked.isMember)
    #expect(asked.count == [700: 2])
  }

  /// A process that's gone isn't the launch's.
  @Test func aProcessThatsGoneIsntAsked() {
    let asked = MembershipAsked(members: [700])
    var windows = LaunchWindows(
      source: FakeWindows(windows: [ScreenWindow(owner: 700)]), started: { _ in nil })
    #expect(windows.owners(isMember: asked.isMember).isEmpty)
    #expect(asked.count.isEmpty)
  }

  /// @see docs/app-runtime.md § "The Dock" - it brings forward the newest process of the
  /// launch with a window on screen
  @Test func theNewestOwnerIsTheLastStarted() {
    let asked = MembershipAsked(members: [700, 705])
    var windows = LaunchWindows(
      source: FakeWindows(windows: [
        ScreenWindow(owner: 700), ScreenWindow(owner: 910), ScreenWindow(owner: 705),
      ]), started: started)
    #expect(windows.newestOwner(isMember: asked.isMember) == 705)
    var none = LaunchWindows(source: FakeWindows(windows: []), started: started)
    #expect(none.newestOwner(isMember: asked.isMember) == nil)
  }

  final class StartTime: @unchecked Sendable {
    var now: Double? = 1
  }
}
