import Foundation
import WrappaExtensionKit

/// A process a command runner runs for a `START`, or for a `RUN` given a signal that
/// takes its process: its execute step's work, which says which program it started and,
/// for a `START`, when it's ready; stopped by the runner's `stop` when its step gave one,
/// and by wrappa otherwise, or when that fails
/// (docs/extensions/executable-handlers.md § "As a process",
/// docs/extensions/extension-protocol.md § "Stopping a started process").
package final class RunnerProcess: Sendable {
  private struct State {
    var pid: pid_t?
    var path: String?
    var belonging: [pid_t] = []
    var failure: String?
    var ended = false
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

  /// docs/extensions/extension-protocol.md § "`started`: the process's program".
  package func started(path: String, pid: pid_t) {
    state.update {
      $0.pid = pid
      $0.path = path
    }
    startedEvent.signal()
  }

  /// docs/extensions/extension-protocol.md § "`ready`: the process is ready".
  package func ready() {
    readyEvent.signal()
  }

  /// docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs" -
  /// stopped with it.
  package func adopt(_ pids: [pid_t]) {
    state.update { $0.belonging += pids }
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
    guard let pid = state.get().pid else { return !state.get().ended }
    return Self.alive(pid)
  }

  package static func alive(_ pid: pid_t) -> Bool {
    Darwin.kill(pid, 0) == 0 || errno == EPERM
  }

  // MARK: Stopping

  /// Stops it, and waits until it has ended: the runner's `stop` first, when its step
  /// gave one, given its time; then, for what's left, `SIGTERM` and `SIGKILL` ten seconds
  /// later, as for a process wrappa stops itself; what belongs to it, and what its work
  /// started, too. Its work is given that long to answer, then ended. Returns how its
  /// work ended.
  @discardableResult
  package func stop() async -> Int32 {
    let found = state.get()
    if let input = stopInput, let pid = found.pid, !found.ended, Self.alive(pid) {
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
    let found = state.get()
    let pids = (found.pid.map { [$0] } ?? []) + found.belonging
    for pid in pids where Self.alive(pid) { Darwin.kill(pid, SIGTERM) }
    container?.signal(SIGTERM)
    let deadline = Date().addingTimeInterval(gracefully ? Container.grace : 0)
    while Date() < deadline {
      if pids.allSatisfy({ !Self.alive($0) }) && (container?.members().isEmpty ?? true)
        && endedEvent.hasHappened
      {
        break
      }
      await pause(0.1)
    }
    for pid in pids where Self.alive(pid) { Darwin.kill(pid, SIGKILL) }
    if let container {
      let left = await container.kill()
      if !left.isEmpty { onWarning(Container.leftMessage(left, of: "the command runner")) }
    }
    if !(await endedEvent.wait(upTo: .seconds(gracefully ? Container.grace : 1))) {
      state.get().cancel?()
      await endedEvent.wait()
    }
    container?.remove()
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
