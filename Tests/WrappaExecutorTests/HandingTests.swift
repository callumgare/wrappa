import Darwin
import Foundation
import Testing

@testable import WrappaExecutor

/// What a `RUN`'s work hands to started processes with `belongs-to` is kept apart for
/// each process, and is never left with no one to end it.
/// @see docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs"
@Suite struct HandingTests {
  /// A process as the step's members list it.
  private func process(_ pid: pid_t, parent: pid_t, group: pid_t, session: pid_t)
    -> ProcessRelations
  {
    ProcessRelations(
      identity: ProcessIdentity(pid: pid, started: UInt64(pid) * 1000), parent: parent,
      group: group, session: session)
  }

  @Test func programsHandedToTwoProcessesStayEachOnes() {
    // The handler 100 (its own session), A and B in it, A's child, B's child.
    let handler = process(100, parent: 1, group: 100, session: 100)
    let a = process(201, parent: 100, group: 100, session: 100)
    let b = process(202, parent: 100, group: 100, session: 100)
    var lineages = Lineages<Int>()
    #expect(lineages.add([201], to: 0, among: [handler, a, b]).isEmpty)
    #expect(lineages.add([202], to: 1, among: [handler, a, b]).isEmpty)
    let childOfA = process(301, parent: 201, group: 100, session: 100)
    let childOfB = process(302, parent: 202, group: 100, session: 100)
    let split = lineages.split([handler, a, b, childOfA, childOfB])
    #expect(Set(split.handed[0] ?? []) == [201, 301])
    #expect(Set(split.handed[1] ?? []) == [202, 302])
    #expect(split.own == [100])
  }

  @Test func eachKeepsTheSessionItLeadsAlone() {
    let handler = process(100, parent: 1, group: 100, session: 100)
    // A and B each in a session of their own (daemons); their children reparented.
    let a = process(201, parent: 1, group: 201, session: 201)
    let b = process(202, parent: 1, group: 202, session: 202)
    var lineages = Lineages<Int>()
    _ = lineages.add([201], to: 0, among: [handler, a, b])
    _ = lineages.add([202], to: 1, among: [handler, a, b])
    let orphanOfA = process(301, parent: 1, group: 201, session: 201)
    let orphanOfB = process(302, parent: 1, group: 202, session: 202)
    let split = lineages.split([handler, orphanOfA, orphanOfB])
    #expect(split.handed[0] == [301])
    #expect(split.handed[1] == [302])
    #expect(split.own == [100])
  }

  @Test func aProgramHandedAgainMovesToTheOtherProcess() {
    let handler = process(100, parent: 1, group: 100, session: 100)
    let a = process(201, parent: 1, group: 201, session: 201)
    var lineages = Lineages<Int>()
    _ = lineages.add([201], to: 0, among: [handler, a])
    _ = lineages.add([201], to: 1, among: [handler, a])
    let split = lineages.split([handler, a])
    #expect(split.handed[0] == nil)
    #expect(split.handed[1] == [201])
  }

  @Test func aPidNotAmongTheStepsIsRefusedAndNoneHanded() {
    let handler = process(100, parent: 1, group: 100, session: 100)
    let a = process(201, parent: 100, group: 100, session: 100)
    var lineages = Lineages<Int>()
    #expect(lineages.add([201, 999], to: 0, among: [handler, a]) == [999])
    #expect(lineages.isEmpty)
  }

  /// @see docs/internals/sandbox-and-processes.md § "Programs a handler names"
  @Test func aProcessBeingStoppedIsHandedNothing() async {
    let runner = RunnerProcess(
      stopInput: nil, stopLimit: .seconds(1), container: nil, askStop: { _, _ in })
    runner.workEnded(failure: nil)
    await runner.end(gracefully: false)
    let owner = RecordingOwner()
    let asked = Locked(false)
    let refused = runner.adopt(HandedShare(key: ObjectIdentifier(runner), owner: owner)) {
      asked.set(true)
      return []
    }
    #expect(refused == nil)
    #expect(!asked.get())
    #expect(owner.retained.get() == 0)
  }

  @Test func aRefusedHandOverIsNotAdopted() {
    let runner = RunnerProcess(
      stopInput: nil, stopLimit: .seconds(1), container: nil, askStop: { _, _ in })
    let owner = RecordingOwner()
    let refused = runner.adopt(HandedShare(key: ObjectIdentifier(runner), owner: owner)) {
      [4242]
    }
    #expect(refused == [4242])
    #expect(owner.retained.get() == 0)
  }
}

private final class RecordingOwner: HandingOwner {
  let retained = Locked(0)
  func handedMembers(to key: ObjectIdentifier) -> [pid_t] { [] }
  func killHanded(to key: ObjectIdentifier) async -> [pid_t] { [] }
  func retainHanded() { retained.update { $0 += 1 } }
  func releaseHanded() { retained.update { $0 -= 1 } }
}
