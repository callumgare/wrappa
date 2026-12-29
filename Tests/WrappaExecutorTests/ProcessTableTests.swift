import Foundation
import Testing

@testable import WrappaExecutor

/// A runner's `belongs-to` names a process by its place among what's alive, oldest
/// first: a `RUN --detach` planned more than once at one place (in a loop) is told apart by which
/// of them it is.
/// @see docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs"
@Suite struct ProcessTableTests {
  private func runnerProcess() -> RunnerProcess {
    RunnerProcess(stopInput: nil, stopLimit: .seconds(1), container: nil, askStop: { _, _ in })
  }

  @Test func theNthStartedAtAPlaceIsTheNthAliveThere() async {
    let table = ProcessTable()
    let first = StartedProcess(name: nil, stage: 0, runner: runnerProcess(), origin: "W:3")
    let other = StartedProcess(name: nil, stage: 0, runner: runnerProcess(), origin: "W:5")
    let second = StartedProcess(name: nil, stage: 0, runner: runnerProcess(), origin: "W:3")
    await table.add(first)
    await table.add(other)
    await table.add(second)
    #expect(await table.started(at: "W:3", occurrence: 0) === first)
    #expect(await table.started(at: "W:3", occurrence: 1) === second)
    #expect(await table.started(at: "W:5", occurrence: 0) === other)
    #expect(await table.started(at: "W:3", occurrence: 2) == nil)
  }
}
