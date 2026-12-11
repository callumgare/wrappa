import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A launch's `ON` bodies, run beside the steps one trigger at a time, and how a launch
// fails beside its steps and ends (split from LaunchSession+Signals.swift).
// - docs/wrappfile/states-and-signals.md § "Where `ON` can be written"
// - docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block"
extension LaunchSession {
  // MARK: Bodies

  /// Runs the bodies of the `ON`s that heard a trigger, one at a time, in order, beside
  /// the steps (docs/wrappfile/states-and-signals.md § "Where `ON` can be written").
  func runBodies() {
    guard signals.bodyRunner == nil, !signals.queue.isEmpty, quitSignal == nil,
      sideFailure == nil
    else { return }
    signals.bodyRunner = Task {
      await Self.$strand.withValue(1) { await self.drainBodies() }
    }
  }

  /// Each body yields once it's done, so a body that runs nothing that waits (a `TRIGGER`
  /// of its own signal, which loops, as a launch allows) never holds the launch: a quit,
  /// the watchers and the main steps get their turn between its passes.
  /// docs/wrappfile/states-and-signals.md § "Signals" - neither limit applies to a launch
  func drainBodies() async {
    while quitSignal == nil, sideFailure == nil, !signals.queue.isEmpty {
      let next = signals.queue.removeFirst()
      signals.current = next
      await runBody(next)
      signals.current = nil
      await Task.yield()
    }
    signals.bodyRunner = nil
  }

  func runBody(_ trigger: QueuedTrigger) async {
    let listener = signals.listeners[trigger.listener]
    var heard: (name: String, data: JSONValue)?
    if case .signal(let name) = listener.listens { heard = (name, trigger.data) }
    bodyFrame = LaunchFrame(heard: heard)
    do throws(LaunchFailure) {
      if let when = listener.when, try !holds(when, at: listener.node) { return }
      log?.line("\(listener.node.named) heard its trigger: running its body")
      _ = try await run(listener.node.body)
    } catch {
      // docs/wrappfile/states-and-signals.md § "Where `ON` can be written" - a step that
      // fails in a body fails the launch, unless it's in a TRY in the body.
      if quitSignal == nil { failLaunch(error) }
    }
  }

  /// A main step waits for the `ON` bodies of its own signals' triggers: those waiting or
  /// running as it ends, and what their bodies trigger in turn. Triggers after that, and
  /// other signals', aren't waited for. A step in a body doesn't wait: bodies run one at
  /// a time, so those come after its own
  /// (docs/wrappfile/states-and-signals.md § "Watching a process").
  func waitForBodies(of keys: Set<String>) async {
    guard Self.strand == 0, !keys.isEmpty else { return }
    var roots = Set(signals.queue.filter { keys.contains($0.key) }.map(\.root))
    if let current = signals.current, keys.contains(current.key) { roots.insert(current.root) }
    guard !roots.isEmpty else { return }
    log?.line("waiting for the ON bodies its signals' triggers run")
    while quitSignal == nil, sideFailure == nil {
      let pending =
        signals.queue.contains { roots.contains($0.root) }
        || signals.current.map { roots.contains($0.root) } ?? false
      if !pending { return }
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  // MARK: Failing and ending

  /// Something beside the steps failed the launch: a body's step, a `--fail-when`, a
  /// watcher's data.
  func failLaunch(_ failure: LaunchFailure) {
    guard sideFailure == nil, quitSignal == nil else { return }
    log?.line("the launch failed beside its steps: \(failure.message)")
    fail(failure)
  }

  /// The launch has failed: the triggers waiting are dropped, nothing waits for a signal
  /// any longer, and the steps running (the main one, and a body's) are ended whole. What
  /// `START` started is stopped at the launch's end, newest first, each ended before the
  /// next, as at a build's failed step
  /// (docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block").
  func fail(_ failure: LaunchFailure) {
    guard sideFailure == nil else { return }
    sideFailure = failure
    signals.queue = []
    signals.watchers.cancelWaits()
    for (step, process) in running { endWhole(process, step: step) }
  }

  /// The launch's end, however it ends: triggers waiting are dropped, an `ON` body running
  /// is left to finish (its step ended first if the launch failed), its signals working
  /// for it, and what's still alive is stopped, newest first, each ended before the next
  /// is stopped (docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block").
  func endTheLaunch(failure: LaunchFailure?) async {
    signals.queue = []
    signals.closing = true
    if let failure, quitSignal == nil { fail(failure) }
    if let runner = signals.bodyRunner { await runner.value }
    signals.ended = true
    signals.polling?.cancel()
    signals.polling = nil
    // docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block" - what's alive is
    // stopped or removed, newest first, each ended before the next.
    while !alive.isEmpty || !mounted.isEmpty {
      if let mount = mounted.last, mount.step > (alive.last?.step ?? -1) {
        mounted.removeLast()
        if let failed = await removeTypeMount(mount, at: LaunchNode(["keyword": "MOUNT"])) {
          log?.line("removing a mount at the launch's end failed: \(failed.message)")
          if failure == nil, quitSignal == nil { fail(failed) }
        }
        continue
      }
      await stopProcess(alive.removeLast())
    }
    signals.watchers.close()
    await endWatches()
    // docs/modules/wine.md § "At launch" - once its processes are stopped and its mounts
    // removed, what a core module left open for the launch is closed, newest first.
    while let closer = launchClosers.popLast() {
      await closer.body()
    }
  }

  /// Keeps a core module's closer for the launch's end, once for each key.
  func atLaunchEnd(_ key: String, _ body: @escaping @Sendable () async -> Void) {
    guard !launchClosers.contains(where: { $0.key == key }) else { return }
    launchClosers.append((key, body))
  }
}
