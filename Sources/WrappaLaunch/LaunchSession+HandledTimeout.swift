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
    timer.cancel()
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
  /// (but what they handed to a started process) sent `SIGTERM`, then `SIGKILL` after the
  /// grace.
  private func timeOutHandled(_ task: Task<Flow, any Error>, from first: Int, after seconds: Double)
    async
  {
    guard quitSignal == nil else { return }
    log?.line("a RUN ran past its --timeout of \(Self.shown(seconds)): ending it")
    task.cancel()
    let steps = first <= stepsStarted ? Array(first...stepsStarted) : []
    for step in steps {
      if let runner = runnerSteps[step] { Task { await runner.end(gracefully: true) } }
    }
    LaunchProcesses.signal(ownMembers(of: steps), SIGTERM)
    try? await Task.sleep(for: .seconds(settings.quitGrace))
    LaunchProcesses.signal(ownMembers(of: steps), SIGKILL)
  }

  /// What steps started that's still alive, but what they handed to a started process.
  private func ownMembers(of steps: [Int]) -> [pid_t] {
    steps.flatMap { step in
      let members = processes.members(step: step)
      return handedSteps[step]?.own(of: members) ?? members
    }
  }
}
