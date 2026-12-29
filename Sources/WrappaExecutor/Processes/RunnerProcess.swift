import Foundation
import WrappaExtensionKit

/// A process a command runner runs for a `RUN --detach`, or for a `RUN` given a signal that
/// takes its process: its execute step's work, which says which program it started and,
/// for a `RUN --detach`, when it's ready; stopped by the runner's `stop` when its step gave one,
/// and by wrappa otherwise, or when that fails
/// (docs/extensions/executable-handlers.md § "As a process",
/// docs/extensions/protocol/actions.md § "Stopping a started process").
package final class RunnerProcess: Sendable {
  private struct State {
    var pid: pid_t?
    /// Its program as it was when its work named it: never signalled once that pid is
    /// another process's.
    var identity: ProcessIdentity?
    var path: String?
    /// Programs other steps handed to it, with what they start.
    var handed: [HandedShare] = []
    var failure: String?
    var ended = false
    /// It's being ended: nothing more is handed to it.
    var stopping = false
    /// Its `stop`, once, however many ask.
    var stop: Task<Int32, Never>?
    var cancel: (@Sendable () -> Void)?
  }

  private let state = Locked(State())
  private let startedEvent = OneTimeEvent()
  private let readyEvent = OneTimeEvent()
  private let endedEvent = OneTimeEvent()
  /// What its step's `stop` is sent; nil when it gave none.
  package let stopInput: JSONValue?
  /// How the runner is asked to stop it: its `input` and the pid, answered once it's
  /// gone; throws when it fails.
  private let askStop: @Sendable (JSONValue, pid_t) async throws -> Void
  /// How long `stop` has before wrappa ends what's left itself (a minute).
  private let stopLimit: Duration
  /// What finds the processes its work started, when it's contained.
  package let container: Container?
  private let onWarning: @Sendable (String) -> Void

  package init(
    stopInput: JSONValue?, stopLimit: Duration, container: Container?,
    askStop: @escaping @Sendable (JSONValue, pid_t) async throws -> Void,
    onWarning: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.stopInput = stopInput
    self.stopLimit = stopLimit
    self.container = container
    self.askStop = askStop
    self.onWarning = onWarning
  }

  // MARK: What the work says

  /// docs/extensions/protocol/needs.md § "`started`: the process's program" - `identity`
  /// is the process as it was read when it was found to be its work's.
  package func started(path: String, identity: ProcessIdentity) {
    let pid = identity.pid
    state.update {
      $0.pid = pid
      $0.identity = identity
      $0.path = path
    }
    startedEvent.signal()
  }

  /// docs/extensions/protocol/needs.md § "`ready`: the process is ready".
  package func ready() {
    readyEvent.signal()
  }

  /// docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs" -
  /// stopped with it, and what they start too. `handing` hands them over, while nothing
  /// can stop it, and returns those it refused. Returns nil, handing nothing over, once
  /// it's being stopped; the pids refused, adopting nothing, when any are.
  package func adopt(_ share: HandedShare, handing: () -> [pid_t]) -> [pid_t]? {
    var result: [pid_t]?
    state.update {
      guard !$0.stopping else { return }
      let refused = handing()
      result = refused
      guard refused.isEmpty else { return }
      if !$0.handed.contains(where: { $0.isSame(as: share) }) {
        share.retainHanded()
        $0.handed.append(share)
      }
    }
    return result
  }

  /// Its work has answered, or failed, with what failed it: every wait ends.
  package func workEnded(failure: String?) {
    state.update {
      $0.ended = true
      $0.failure = failure
    }
    endedEvent.signal()
    startedEvent.signal()
    readyEvent.signal()
  }

  /// How its work is cancelled, for one that won't end.
  package func cancelling(with cancel: @escaping @Sendable () -> Void) {
    state.update { $0.cancel = cancel }
  }

  // MARK: Waiting

  package var pid: pid_t? { state.get().pid }
  package var path: String? { state.get().path }
  /// Why its work failed, once it has ended; nil while it runs, or when it succeeded.
  package var failure: String? { state.get().failure }
  package var hasEnded: Bool { state.get().ended }

  /// Waits until it has said which program it started: its pid, or nil when its work
  /// ended first.
  package func waitStarted() async -> pid_t? {
    await startedEvent.wait()
    return state.get().pid
  }

  /// Waits until it's ready: false when its work ended first.
  package func waitReady() async -> Bool {
    await readyEvent.wait()
    return !state.get().ended
  }

  /// Waits until its work has ended: 0 when it succeeded, 1 when it failed.
  @discardableResult
  package func wait() async -> Int32 {
    await endedEvent.wait()
    return state.get().failure == nil ? 0 : 1
  }

  /// Whether its program is still alive.
  package var isAlive: Bool {
    let found = state.get()
    guard let identity = found.identity else { return found.pid == nil && !found.ended }
    return identity.isAlive
  }

  /// How it ended, as a watcher of its process reads it: nil while its program is alive
  /// or its work runs, then its work's (0 when it answered, 1 when it failed). Its
  /// program isn't wrappa's child, so its own status can't be read
  /// (docs/extensions/protocol/needs.md § "`started`: the process's program").
  package var exitStatus: Int32? {
    let found = state.get()
    guard found.ended, !isAlive else { return nil }
    return found.failure == nil ? 0 : 1
  }

  // MARK: Stopping

  /// Stops it, and waits until it has ended: the runner's `stop` first, when its step
  /// gave one, given its time; then, for what's left, `SIGTERM` and `SIGKILL` ten seconds
  /// later, as for a process wrappa stops itself; what belongs to it, and what its work
  /// started, too. Its work is given that long to answer, then ended. Returns how its
  /// work ended. It's stopped once, however many ask.
  @discardableResult
  package func stop() async -> Int32 {
    var stop: Task<Int32, Never>?
    state.update {
      stop = $0.stop ?? Task { await self.stopOnce() }
      $0.stop = stop
    }
    return await stop?.value ?? 1
  }

  private func stopOnce() async -> Int32 {
    let found = state.get()
    if let input = stopInput, let pid = found.pid, !found.ended, found.identity?.isAlive == true {
      let ask = askStop
      let asked = Task { try await ask(input, pid) }
      let answered = await Self.within(stopLimit) {
        do {
          try await asked.value
          return true
        } catch {
          return false
        }
      }
      if answered != true {
        asked.cancel()
        onWarning(
          "the command runner's stop "
            + (answered == nil ? "didn't answer in time" : "failed")
            + ", so wrappa ended the process itself")
      }
    }
    await end(gracefully: true)
    return state.get().failure == nil ? 0 : 1
  }

  /// Ends it and what's left of it: `SIGTERM`, then `SIGKILL` after the grace; its work
  /// given as long to answer, then cancelled.
  package func end(gracefully: Bool) async {
    var found = state.get()
    state.update {
      $0.stopping = true
      found = $0
      // Taken, so a second end doesn't let go of them twice.
      $0.handed = []
    }
    // Its program only while it's the process its work named, never a pid reused since.
    let program = found.identity
    let handed = found.handed
    program?.signal(SIGTERM)
    container?.signal(SIGTERM)
    for programs in handed {
      for pid in programs.handedMembers() { Darwin.kill(pid, SIGTERM) }
    }
    let deadline = Date().addingTimeInterval(gracefully ? Container.grace : 0)
    while Date() < deadline {
      if !(program?.isAlive ?? false) && (container?.members().isEmpty ?? true)
        && handed.allSatisfy({ $0.handedMembers().isEmpty }) && endedEvent.hasHappened
      {
        break
      }
      await pause(0.1)
    }
    program?.signal(SIGKILL)
    if let container {
      let left = await container.kill()
      if !left.isEmpty { onWarning(Container.leftMessage(left, of: "the command runner")) }
    }
    for programs in handed {
      let left = await programs.killHanded()
      if !left.isEmpty {
        onWarning(Container.leftMessage(left, of: "what was handed to the process"))
      }
      programs.releaseHanded()
    }
    if !(await endedEvent.wait(upTo: .seconds(gracefully ? Container.grace : 1))) {
      state.get().cancel?()
      await endedEvent.wait()
    }
    // What it handed to another started process keeps the files until that one's done.
    if let container, !container.hasHandedOver { container.remove() }
  }

  /// The value of `body` if it ends within `limit`; nil when it doesn't.
  static func within<Value: Sendable>(
    _ limit: Duration, _ body: @escaping @Sendable () async -> Value
  ) async -> Value? {
    let result = Locked<Value?>(nil)
    let done = OneTimeEvent()
    let task = Task {
      result.set(await body())
      done.signal()
    }
    if await done.wait(upTo: limit) { return result.get() }
    task.cancel()
    return nil
  }
}
