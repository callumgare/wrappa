import Foundation

/// Runs a program to its end, contained: handing on each line it writes as it writes it,
/// and, once it exits, waiting for what it left to end by itself, then stopping the rest
/// (docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes").
package enum ProgramRunner {
  /// Runs `executable` in `sandbox`, starting in `workingDirectory`, with exactly
  /// `environment`. Its marker and control files go in `containment`, a folder the step
  /// can't write. Returns its exit status, or 128 plus the signal that ended it; throws
  /// `TimedOut` once it has run for `timeout` seconds, having ended it and all it
  /// started. Cancelling ends them too. What it left that couldn't be ended is handed to
  /// `onWarning`.
  package static func run(
    _ executable: String, arguments: [String], environment: [String: String],
    workingDirectory: URL, sandbox: SandboxProfile, containment: URL, timeout: Double? = nil,
    signals: (any StepSignals)? = nil, outputFolder: URL? = nil,
    files: ProcessOutputFiles? = nil,
    onWarning: @escaping @Sendable (String) -> Void = { _ in },
    onOutput: @escaping @Sendable (OutputStream, String) -> Void
  ) async throws -> Int32 {
    let container = try Container(folder: containment)
    defer { container.remove() }
    let profileFile = container.folder.appending(path: "sandbox.sb")
    try sandbox.text(container: container)
      .write(to: profileFile, atomically: true, encoding: .utf8)
    let process = try SpawnedProcess.spawn(
      "/usr/bin/sandbox-exec",
      arguments: ["-f", profileFile.path(percentEncoded: false), executable] + arguments,
      environment: environment, workingDirectory: workingDirectory, suspended: signals != nil,
      files: files, onOutput: onOutput)
    let ended = Flag()
    let cancelled = Flag()
    // docs/wrapp/processes-and-mounts.md § "Ending a process early" - its
    // --fail-when or --done-when signal ends it.
    let endedBy = Locked<StepEnding?>(nil)
    let monitored = MonitoredProcess(
      name: nil, pid: process.pid, path: executable,
      folder: outputFolder ?? containment, exitStatus: { process.exitStatus },
      finished: { process.hasFinished }, isBeingEnded: { ended.isSet || cancelled.isSet })
    var ending: Task<Void, Never>?
    if let signals {
      await signals.started(monitored)
      // docs/wrapp/states-and-signals.md § "Arming a signal" - what's armed with it,
      // and the wait for its --fail-when or --done-when, are in place before it runs.
      process.resume()
      ending = Task {
        guard let reason = await signals.ending() else { return }
        endedBy.set(reason)
        if process.exitStatus == nil { end(process, container) }
      }
    }
    if let timeout {
      timerQueue.asyncAfter(deadline: .now() + timeout) {
        if process.exitStatus == nil {
          ended.set()
          end(process, container)
        }
      }
    }
    let status = await withTaskCancellationHandler {
      await process.exit()
    } onCancel: {
      cancelled.set()
      end(process, container)
    }
    // The wait after the command isn't counted against its timeout: the timeout is the
    // command's own.
    let left =
      ended.isSet || endedBy.get() != nil || Task.isCancelled
      ? await container.stop() : await container.settle()
    if !left.isEmpty { onWarning(Container.leftMessage(left, of: "the step")) }
    await process.waitForOutput(SpawnedProcess.outputGrace)
    // docs/wrapp/states-and-signals.md § "Watching a process" - its watchers are
    // read a last time once it has exited, and a --fail-when or --done-when signal that
    // read finds ends the step as one found before it would have
    // (docs/wrapp/processes-and-mounts.md § "Ending a process early").
    await signals?.ended(monitored)
    ending?.cancel()
    await ending?.value
    let signalled = endedBy.get()
    if Task.isCancelled { throw CancellationError() }
    switch signalled {
    case .done?, .stoppedByOwn?: return 0
    case .failed(let signal)?: throw EndedBySignal(signal: signal)
    case .failedByOwn(let reason)?: throw FailedByOwn(reason)
    case nil: break
    }
    if ended.isSet, let timeout { throw TimedOut(seconds: timeout) }
    return status
  }

  /// Ends a process and what it started: `SIGTERM` now, `SIGKILL` once the grace has
  /// passed. Neither is sent to its group once it has been reaped, when its pid may be
  /// another process's (``SpawnedProcess/signalGroup(_:)``).
  static func end(_ process: SpawnedProcess, _ container: Container) {
    process.signalGroup(SIGTERM)
    container.signal(SIGTERM)
    timerQueue.asyncAfter(deadline: .now() + Container.grace) {
      process.signalGroup(SIGKILL)
      container.signal(SIGKILL)
    }
  }
}

/// A command that ran past its `--timeout`, which fails its step.
package struct TimedOut: Error, CustomStringConvertible {
  var seconds: Double

  package init(seconds: Double) {
    self.seconds = seconds
  }

  package var description: String {
    let shown = seconds == seconds.rounded() ? "\(Int(seconds))s" : "\(seconds)s"
    return "ran past its --timeout of \(shown), so it was ended"
  }
}

/// A value set from any thread.
package final class Locked<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Value

  package init(_ value: Value) { self.value = value }

  package func set(_ new: Value) { lock.withLock { value = new } }
  package func get() -> Value { lock.withLock { value } }
  /// Changes the value in place, under the lock.
  package func update(_ change: (inout Value) -> Void) { lock.withLock { change(&value) } }
}

/// A flag set once, from any thread.
package final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  package init() {}

  package func set() { lock.withLock { value = true } }
  /// Sets it, and returns whether this call did: false once it was already set.
  func setOnce() -> Bool {
    lock.withLock {
      defer { value = true }
      return !value
    }
  }
  package var isSet: Bool { lock.withLock { value } }
}
