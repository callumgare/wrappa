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

/// A probe that finds, on each read, the moments given for it, in turn.
private struct LinesByRead: WatcherProbe {
  var reads: [[String]]

  mutating func read(now: Date, final: Bool) -> [Found] {
    guard !reads.isEmpty else { return [] }
    return reads.removeFirst().map { ["line": .text($0)] }
  }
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

  /// A `QUIET` whose spell a read ends with a trigger of one of its signals doesn't
  /// trigger in that read, so that trigger, once heard, doesn't ready it to trigger twice
  /// for one spell, however late the read comes.
  /// @see docs/wrappfile/states-and-signals.md § "`QUIET`: nothing for a while" - each
  /// trigger of one of its signals restarts the count; it triggers once a quiet spell
  @Test func aQuietSpellEndedInTheReadThatFindsATriggerDoesNotTrigger() {
    var watchers = SignalWatchers<String, Int>(quiet: ["stuck": (["logged"], 2)])
    watchers.add(
      .init(key: "logged", owner: "stage", probe: LinesByRead(reads: [[], ["started"]]), at: 1))
    let start = Date()
    func read(at seconds: Double) -> [String] {
      let now = start.addingTimeInterval(seconds)
      let read = watchers.read(now: now, isFinal: { _ in false })
      for (key, _, _) in read.found { watchers.heard(key, .object([:]), now: now) }
      return read.found.map(\.key) + read.quiet
    }
    // The count starts at the first read; the next comes late, as a stalled poll does,
    // and finds the line written meanwhile.
    #expect(read(at: 0) == [])
    #expect(read(at: 11) == ["logged"])
    #expect(read(at: 12) == [])
    #expect(read(at: 13) == ["stuck"])
    #expect(read(at: 20) == [])
  }
}
