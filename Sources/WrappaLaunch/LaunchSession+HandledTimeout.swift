import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit

// A `RUN` whose command a command runner runs keeps its `--timeout`.
// - docs/wrappfile/processes-and-mounts.md § "Command runners"
extension LaunchSession {
  /// The runner's steps, in the step's place; a `RUN`'s ended, and the step failed, once
  /// its `--timeout` has passed, as its command would be
  /// (docs/wrappfile/instructions.md § "RUN").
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
      expired.set(true)
      await self.timeOutHandled(task, from: first, after: seconds)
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

  /// A handled `RUN` past its `--timeout`: its work cancelled, and what its steps started
  /// sent `SIGTERM`, then `SIGKILL` once the grace has passed (or as soon as it has all
  /// ended); never what they handed to a started process, which is that process's to end
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  private func timeOutHandled(_ task: Task<Flow, any Error>, from first: Int, after seconds: Double)
    async
  {
    guard quitSignal == nil else { return }
    log?.line("a RUN ran past its --timeout of \(Self.shown(seconds)): ending it")
    let steps = first <= stepsStarted ? Array(first...stepsStarted) : []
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
