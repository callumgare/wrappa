import Foundation
import Testing

@testable import WrappaExecutor

/// A probe that finds a moment for each line given it, read once.
private struct GivenLines: WatcherProbe {
  var pending: [String]

  mutating func read(now: Date, final: Bool) -> [Found] {
    defer { pending = [] }
    return pending.map { ["line": .text($0)] }
  }

  mutating func rebase(from old: URL, to new: URL) {}
}

@Suite struct SignalWatchersTests {
  /// @see docs/wrappfile/states-and-signals.md § "Arming a signal"
  @Test func aWatcherArmedUntilItsFirstTriggerGivesOneMomentPerRead() {
    var watchers = SignalWatchers<String, Int>()
    watchers.add(
      .init(key: "up", owner: "once", probe: GivenLines(pending: ["a", "b", "c"]), at: 1))
    watchers.add(.init(key: "log", owner: "step", probe: GivenLines(pending: ["a", "b"]), at: 2))
    let read = watchers.read(isFinal: { _ in false }, firstOnly: { $0.owner == "once" })
    #expect(read.found.map(\.key) == ["up", "log", "log"])
  }

  @Test func aTriggerBeforeItsWaitIsKeptForIt() async {
    var watchers = SignalWatchers<String, Int>()
    let id = watchers.expect(["up"])
    watchers.heard("up", .object([:]))
    let heard = await withCheckedContinuation { continuation in
      watchers.park(id, closed: false, continuation)
    }
    #expect(heard?.key == "up")
  }
}
