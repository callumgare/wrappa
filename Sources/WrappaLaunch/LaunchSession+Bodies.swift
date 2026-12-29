import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A launch's `ON` bodies, run beside the steps one trigger at a time, and how a launch
// fails beside its steps and ends (split from LaunchSession+Signals.swift).
// - docs/wrapp/variables-and-signals.md § "Where `ON` can be written"
// - docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"
extension LaunchSession {
  // MARK: Bodies

  /// Runs the bodies of a strand's `ON`s that heard a trigger, one at a time, in order,
  /// beside the steps (docs/wrapp/variables-and-signals.md § "Where `ON` can be written").
  func runBodies(on strand: Int) {
    guard let waiting = signals.strands[strand], waiting.runner == nil, !waiting.queue.isEmpty,
      quitSignal == nil, sideFailure == nil
    else { return }
    signals.strands[strand]?.runner = Task {
      await Self.$strand.withValue(strand) { await self.drainBodies(on: strand) }
    }
  }

  /// The triggers waiting are dropped, on every strand; a body running goes on, and so do
  /// those its own steps wait for, unless `all` are dropped.
  func dropWaitingTriggers(all: Bool = true) {
    for strand in signals.strands.keys {
      // Worked out before it's stored: `isLeftToRun` reads what's being changed.
      let kept = (signals.strands[strand]?.queue ?? []).filter {
        !all && isLeftToRun($0.listener)
      }
      signals.strands[strand]?.queue = kept
    }
  }

  /// Whether a trigger an `ON` hears runs its body: any does while the launch's steps run;
  /// once they've ended, one in the `WITH` of a step a body left to finish waits for, as its
  /// `STOP` or `READY` may be what ends the wait.
  /// - docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"
  func isLeftToRun(_ listener: LaunchListener) -> Bool {
    guard signals.closing else { return true }
    guard let step = listener.step, let statement = signals.statements[step] else { return false }
    return !statement.isDetached || signals.startsWaiting.contains(step)
  }

  /// Each body yields once it's done, so a body that runs nothing that waits (a `TRIGGER`
  /// of its own signal, which loops, as a launch allows) never holds the launch: a quit,
  /// the watchers and the main steps get their turn between its passes.
  /// docs/wrapp/variables-and-signals.md § "Signals" - neither limit applies to a launch
  func drainBodies(on strand: Int) async {
    while quitSignal == nil, sideFailure == nil,
      let next = signals.strands[strand]?.queue.first
    {
      signals.strands[strand]?.queue.removeFirst()
      signals.strands[strand]?.current = next
      await runBody(next)
      signals.strands[strand]?.current = nil
      await Task.yield()
    }
    frames[strand] = nil
    signals.strands[strand]?.runner = nil
  }

  private func runBody(_ trigger: QueuedTrigger) async {
    let listener = trigger.listener
    frames[Self.strand] = listener.frame(hearing: trigger.data)
    do throws(LaunchFailure) {
      if let when = listener.when, try !holds(when, at: listener.node) { return }
      log?.line("\(listener.node.named) heard its trigger: running its body")
      _ = try await run(listener.node.body)
    } catch {
      // docs/wrapp/variables-and-signals.md § "Where `ON` can be written" - a step that
      // fails in a body fails the launch, unless it's in a TRY in the body.
      if quitSignal == nil { failLaunch(error) }
    }
  }

  /// A main step waits for the `ON` bodies of its own signals' triggers: those waiting or
  /// running as it ends, and what their bodies trigger in turn. Triggers after that, and
  /// other signals', aren't waited for. A step in a body doesn't wait: bodies run one at
  /// a time, so those come after its own
  /// (docs/wrapp/variables-and-signals.md § "Watching a process").
  ///
  /// Nor does a main step go on before the bodies `step`'s own `WITH` heard triggers for,
  /// and those they trigger in turn, are done.
  func waitForBodies(of keys: Set<String> = [], step: Int) async {
    guard Self.strand == LaunchStrand.main else { return }
    let heard = signals.strands.values.flatMap(\.waitingOrRunning)
    let roots = Set(heard.filter { keys.contains($0.key) }.map(\.root))
    await waitWhilePending { roots.contains($0.root) || $0.origins.contains(step) }
  }

  /// Waits until no trigger `isPending` picks is waiting, or has its body running.
  func waitWhilePending(_ isPending: (QueuedTrigger) -> Bool) async {
    var said = false
    while quitSignal == nil, sideFailure == nil,
      signals.strands.values.contains(where: { $0.waitingOrRunning.contains(where: isPending) })
    {
      if !said { log?.line("waiting for the ON bodies its signals' triggers run") }
      said = true
      // Not a task's sleep, which a cancelled one's doesn't wait for.
      await pause(0.02)
    }
  }

  // MARK: Failing and ending

  /// Something beside the steps failed the launch: a body's step, the `FAIL`
  /// of a `RUN --detach`'s `WITH`, a watcher's data.
  func failLaunch(_ failure: LaunchFailure) {
    guard sideFailure == nil, quitSignal == nil else { return }
    log?.line("the launch failed beside its steps: \(failure.message)")
    fail(failure)
  }

  /// The launch has failed: the triggers waiting are dropped, nothing waits for a signal
  /// any longer, and the steps running (the main one, and a body's) are ended whole. What
  /// `RUN --detach` started is stopped at the launch's end, newest first, each ended before the
  /// next, as at a build's failed step
  /// (docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block").
  func fail(_ failure: LaunchFailure) {
    guard sideFailure == nil else { return }
    sideFailure = failure
    dropWaitingTriggers()
    signals.watchers.cancelWaits()
    for (step, process) in running { endWhole(process, step: step) }
    for step in waitedWork {
      let work = handlerWork[step]
      guard let runner = runnerSteps[step] else {
        work?.cancel()
        continue
      }
      // Its program first, so the handler can say how it ended.
      Task {
        await runner.end(gracefully: true)
        work?.cancel()
      }
    }
  }

  /// The launch's end, however it ends: triggers waiting are dropped, an `ON` body running
  /// is left to finish (its step ended first if the launch failed), its signals working
  /// for it, and what's still alive is stopped, newest first, each ended before the next
  /// is stopped (docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block").
  func endTheLaunch(failure: LaunchFailure?) async {
    signals.closing = true
    dropWaitingTriggers(all: false)
    if let failure, quitSignal == nil { fail(failure) }
    // One body's end can leave another's running, of a statement it ran.
    while let runner = signals.strands.values.lazy.compactMap(\.runner).first {
      await runner.value
    }
    signals.ended = true
    signals.polling?.cancel()
    signals.polling = nil
    // docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block" - what's alive is
    // stopped or removed, newest first, each ended before the next.
    while !alive.isEmpty || !mounted.isEmpty {
      if let mount = mounted.last, mount.step > (alive.last?.step ?? -1) {
        mounted.removeLast()
        let failed = await removeTypeMount(mount, at: LaunchNode(["keyword": "MOUNT"]))
        if let failed {
          log?.line("removing a mount at the launch's end failed: \(failed.message)")
        }
        unremoved(failed, after: failure)
        continue
      }
      unremoved(await stopProcess(alive.removeLast()), after: failure)
    }
    signals.watchers.close()
    await endWatches()
    // docs/modules/wine/prefix.md § "At launch" - once its processes are stopped and its mounts
    // removed, what a core module left open for the launch is closed, newest first.
    while let closer = launchClosers.popLast() {
      await closer.body()
    }
  }

  /// A mount that couldn't be removed at the launch's end fails it, unless it has already.
  private func unremoved(_ failed: LaunchFailure?, after failure: LaunchFailure?) {
    if let failed, failure == nil, quitSignal == nil { fail(failed) }
  }

  /// Keeps a core module's closer for the launch's end, once for each key.
  func atLaunchEnd(_ key: String, _ body: @escaping @Sendable () async -> Void) {
    guard !launchClosers.contains(where: { $0.key == key }) else { return }
    launchClosers.append((key, body))
  }
}
