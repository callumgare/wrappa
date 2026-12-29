import Foundation
import WrappaExecutor
import WrappaExtensionKit

// What a `RUN --detach`'s process has in a launch beyond its start: its `--timeout`, and
// its `WITH`'s mounts.
// - docs/wrapp/instructions/run.md § "`RUN --detach`"
// - docs/wrapp/processes-and-mounts.md § "Ending a process early"
extension LaunchSession {
  /// Ends a started process once it has run past its `--timeout`, unless it has ended or
  /// something is ending it: that fails the launch, as a `FAIL` in its `WITH` does, or its
  /// step while that waits for it to be ready.
  func limitDetached(_ step: Int, to seconds: Double?) {
    guard let seconds else { return }
    Task {
      do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
      self.timeOutDetached(step, after: seconds)
    }
  }

  private func timeOutDetached(_ step: Int, after seconds: Double) {
    let statement = signals.statements[step]
    guard quitSignal == nil, let entry = alive.first(where: { $0.step == step }),
      entry.exitStatus == nil, statement?.ending == nil, statement?.isBeingEnded != true
    else { return }
    timedOut.insert(step)
    signals.statements[step]?.isBeingEnded = true
    log?.line("step \(step) ran past its --timeout of \(Self.shown(seconds)): ending it")
    let isStarting = signals.startsWaiting.contains(step)
    endStarted(step)
    if let id = signals.readyWaits[step] { cancelWait(id) }
    if !isStarting, let failure = timedOutFailure(entry.node, step: step) { failLaunch(failure) }
  }

  /// A detached step's failure once its `--timeout` has ended it; nil when it hasn't.
  func timedOutFailure(_ node: LaunchNode, step: Int) -> LaunchFailure? {
    guard timedOut.contains(step), let seconds = try? timeoutSeconds(node) else { return nil }
    return failure(
      node, "its command ran past its --timeout of \(Self.shown(seconds)), so it was ended")
  }

  /// Removes a process's `WITH`'s mounts, newest first, once it has ended; what failed
  /// first, if anything. They're removed once, however many ask, and each waits for that.
  func removeMounts(_ mounts: LaunchProcessMounts, at node: LaunchNode) async -> LaunchFailure? {
    let removing =
      mounts.removing
      ?? Task {
        var failed: LaunchFailure?
        for mount in mounts.placed.reversed() {
          let removed = await self.removeTypeMount(mount, at: node)
          failed = failed ?? removed
        }
        if let failed {
          self.log?.line("removing a mount of \(node.named) failed: \(failed.message)")
        }
        return failed
      }
    mounts.removing = removing
    return await removing.value
  }
}

/// What's in place for a `RUN --detach`'s process, its `WITH`'s mounts, shared by whatever may
/// end it: its `STOP`, a `WAIT`, a failed start or the launch's end. Only ``LaunchSession``,
/// an actor, reads or writes it.
final class LaunchProcessMounts: @unchecked Sendable {
  var placed: [LaunchTypeMount] = []
  /// Whether a process has them, so whatever ends it removes them.
  var isTaken = false
  var removing: Task<LaunchFailure?, Never>?
}

extension AliveProcess {
  /// Its exit status, or its runner's program's; nil while it runs.
  var exitStatus: Int32? { process?.exitStatus ?? runner?.exitStatus }
}
