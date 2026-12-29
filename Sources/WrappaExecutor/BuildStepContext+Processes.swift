import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

// A process a step starts that runs beside the steps after it: a `RUN --detach`'s.
extension BuildStepContext {
  /// docs/wrapp/instructions/run.md § "`RUN --detach`" - run as a RUN's command is, in a sandbox of
  /// its own, its profile fixed as it starts; ready once started.
  package func startProcess(
    _ executable: String, arguments: [String], environment: [String: String],
    timeout: Double? = nil, mounts placed: [PlacedMount] = []
  ) async throws {
    if !placed.isEmpty { processMounts.keep { await self.removeMounts(placed) } }
    do {
      try await start(executable, arguments, environment, timeout: timeout)
    } catch {
      await processMounts.notStarted()
      throw error
    }
  }

  private func start(
    _ executable: String, _ arguments: [String], _ environment: [String: String],
    timeout: Double?
  ) async throws {
    guard let session else { throw Refusal("a process can't be started here") }
    let folder = session.folder.appending(
      path: "processes/\(place.number)", directoryHint: .isDirectory)
    let processTemporary = folder.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: processTemporary, withIntermediateDirectories: true)
    var environment = environment
    for key in ["HOME", "TMPDIR"] {
      environment[key] = processTemporary.path(percentEncoded: false)
    }
    let container = try Container(
      folder: folder.appending(path: "containment", directoryHint: .isDirectory))
    let profileFile = container.folder.appending(path: "sandbox.sb")
    try await sandbox(temporary: processTemporary).text(container: container)
      .write(to: profileFile, atomically: true, encoding: .utf8)
    let files = try ProcessOutputFiles(folder: folder)
    let name = place.asName
    let onProcessOutput = session.onProcessOutput
    let startedEvents = self.startedEvents
    let process = try SpawnedProcess.spawn(
      "/usr/bin/sandbox-exec",
      arguments: ["-f", profileFile.path(percentEncoded: false), executable] + arguments,
      environment: environment, workingDirectory: contents, suspended: signals != nil, files: files
    ) { stream, line in
      if let startedEvents {
        startedEvents.output(stream, line)
      } else {
        onProcessOutput(name, stream, line)
      }
    }
    // docs/wrapp/processes-and-mounts.md § "What ends them" - a store a mount links to
    // stays locked until the process, which can write it, ends, even once it's unmounted.
    let mounts = self.mounts
    let held = await mounts?.holdLinkedLocks() ?? []
    let beingEnded = Flag()
    let monitored = MonitoredProcess(
      name: name, pid: process.pid, path: executable, folder: folder,
      exitStatus: { process.exitStatus }, finished: { process.hasFinished },
      isBeingEnded: { beingEnded.isSet })
    let (signals, processMounts) = (self.signals, self.processMounts)
    let started = StartedProcess(
      name: name, stage: place.stage, process: process, container: container,
      temporary: processTemporary, beingEnded: beingEnded, mounts: processMounts,
      onWarning: onWarning,
      onEnd: {
        for lock in held { await mounts?.release(lock) }
        // docs/wrapp/variables-and-signals.md § "Watching a process" - its watchers are
        // read a last time, and what it armed is disarmed.
        await signals?.processEnded(monitored)
      }, onEnded: { startedEvents?.ended($0) })
    processMounts.started()
    await session.processes.add(started)
    if let timeout { started.limit(to: timeout) { await signals?.failed($0) } }
    guard let signals else { return }
    // docs/wrapp/variables-and-signals.md § "When a signal listens" - its WITH's
    // ONs listen from its start, and a READY there is waited for before the next step.
    await signals.started(monitored)
    let table = session.processes
    await signals.stoppable(monitored, by: started)
    // docs/wrapp/variables-and-signals.md § "When a signal listens" - what's armed with it is
    // armed as it starts: it was held until then, so a watcher misses nothing it writes.
    process.resume()
    let ready = await withTaskCancellationHandler {
      await signals.ready(monitored)
    } onCancel: {
      started.end()
    }
    if Task.isCancelled { throw CancellationError() }
    guard ready else {
      if await table.remove(started) { await started.stop() }
      throw Refusal(
        "the process ended before it was ready, with status "
          + "\(process.exitStatus ?? -1)")
    }
  }
}

/// What's in place for a process a step starts, the `MOUNT`s of its `WITH`: removed, newest
/// first, once the process has ended and its `STOP`, its `WAIT` or its stage's end has seen
/// to it, or at once when it never started
/// (docs/wrapp/instructions/run.md § "`RUN --detach`").
package final class ProcessMounts: Sendable {
  package typealias Removal = @Sendable () async throws -> Void

  private struct State {
    var removals: [Removal] = []
    var started = false
    /// What failed first of those removed.
    var failure: (any Error)?
  }

  private let state = Locked(State())

  /// Something placed, and what removes it.
  package func keep(_ removal: @escaping Removal) {
    state.update { $0.removals.append(removal) }
  }

  /// The process has started: what's placed is its, until it ends.
  package func started() { state.update { $0.started = true } }

  /// The step failed: what's placed is removed, unless a process that started has it.
  /// Returns what failed first, if anything.
  @discardableResult
  package func notStarted() async -> (any Error)? {
    state.get().started ? nil : await removeAll()
  }

  /// Removes what's placed; what failed first, if anything.
  package func removeAll() async -> (any Error)? {
    var taken: [Removal] = []
    state.update { state in
      taken = state.removals
      state.removals = []
    }
    for removal in taken.reversed() {
      do {
        try await removal()
      } catch {
        state.update { $0.failure = $0.failure ?? error }
      }
    }
    return state.get().failure
  }
}
