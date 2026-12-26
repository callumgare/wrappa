import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit

// A `RUN` whose command a command runner runs keeps its `--timeout`.
// - docs/wrapp/processes-and-mounts.md § "Command runners"
extension LaunchSession {
  /// The number of the step starting now, on the strand running it.
  func nextStep() -> Int {
    stepsStarted += 1
    stepStrands[stepsStarted] = Self.strand
    return stepsStarted
  }

  /// The runner's steps, in the step's place; a `RUN`'s ended, and the step failed, once
  /// its `--timeout` has passed, as its command would be
  /// (docs/wrapp/instructions/run.md § "RUN").
  func runHandled(_ node: LaunchNode, by handling: JSONValue) async throws(LaunchFailure)
    -> Flow
  {
    guard node.keyword == "RUN", let seconds = try timeoutSeconds(node) else {
      return try await runHandledSteps(node, by: handling)
    }
    let first = stepsStarted + 1
    let task = Task { () async throws -> Flow in
      try await self.runHandledSteps(node, by: handling)
    }
    let expired = Locked(false)
    let timer = Task {
      do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
      guard let steps = self.stepsToTimeOut(from: first) else { return }
      expired.set(true)
      await self.timeOutHandled(task, steps: steps, after: seconds)
    }
    let result = await withTaskCancellationHandler {
      await task.result
    } onCancel: {
      task.cancel()
    }
    // A timeout under way ends what the steps started given its full grace: cancelling
    // the timer only cuts short its wait for the timeout itself.
    timer.cancel()
    await timer.value
    if expired.get() && quitSignal == nil {
      throw failure(
        node, "its command ran past its --timeout of \(Self.shown(seconds)), so it was ended")
    }
    switch result {
    case .success(let flow): return flow
    case .failure(let error): throw (error as? LaunchFailure) ?? failure(node, "\(error)")
    }
  }

  /// The steps a `--timeout` ends: those started since the handled `RUN`'s `first`, but the
  /// steps running beside it, its own `WITH`'s bodies' included. Nil once its command
  /// has ended, or its own `STOP` or `FAIL` is ending it: the time is the command's alone.
  private func stepsToTimeOut(from first: Int) -> [Int]? {
    let steps = first <= stepsStarted ? Array(first...stepsStarted) : []
    let own = steps.filter { stepStrands[$0] == Self.strand }
    let decided = own.contains { step in
      signals.statements[step].map { $0.ending != nil || $0.isFinishing } ?? false
    }
    return decided ? nil : own
  }

  /// A handled `RUN` past its `--timeout`: its work cancelled, and what its steps started
  /// sent `SIGTERM`, then `SIGKILL` once the grace has passed (or as soon as it has all
  /// ended); never what they handed to a started process, which is that process's to end
  /// (docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs").
  private func timeOutHandled(
    _ task: Task<Flow, any Error>, steps: [Int], after seconds: Double
  ) async {
    guard quitSignal == nil else { return }
    log?.line("a RUN ran past its --timeout of \(Self.shown(seconds)): ending it")
    for step in steps { signals.statements[step]?.isBeingEnded = true }
    // Taken before the work is cancelled, as each step lets go of its own as it ends.
    let handed = steps.compactMap { step in handedSteps[step].map { (step, $0) } }
    let found = Dictionary(handed) { one, _ in one }
    task.cancel()
    for step in steps {
      if let runner = runnerSteps[step] { Task { await runner.end(gracefully: true) } }
    }
    let processes = self.processes
    let own = { Self.ownMembers(of: steps, in: processes, handed: found) }
    LaunchProcesses.signal(own(), SIGTERM)
    let deadline = Date().addingTimeInterval(settings.quitGrace)
    while Date() < deadline, !own().isEmpty, quitSignal == nil {
      await pause(0.1)
    }
    // A quit ends what's left itself, after its own grace.
    guard quitSignal == nil else { return }
    LaunchProcesses.signal(own(), SIGKILL)
  }

  /// What steps started that's still alive, but what they handed to a started process.
  private static func ownMembers(
    of steps: [Int], in processes: LaunchProcesses, handed: [Int: LaunchHanded]
  ) -> [pid_t] {
    steps.flatMap { step in
      let members = processes.members(step: step)
      return handed[step]?.own(of: members) ?? members
    }
  }
}
