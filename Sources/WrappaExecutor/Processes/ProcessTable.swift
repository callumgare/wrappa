import Foundation
import Synchronization

/// A process a `START` started, in a sandbox of its own, and what it writes, kept in the
/// build's session folder as `stdout`, `stderr` and `output`, both streams merged in the
/// order they're read (docs/wrapp/states-and-signals.md § "Watching a process").
package final class StartedProcess: Sendable {
  /// Its `AS` name; nil for an unnamed one.
  package let name: String?
  /// The stage it was started in, by its place in the plan: it's stopped at its end.
  package let stage: Int
  let process: SpawnedProcess?
  let container: Container?
  /// A command runner's, which its runner's work runs (docs/extensions/executable-handlers.md
  /// § "As a process").
  package let runner: RunnerProcess?
  /// Its `HOME` and `TMPDIR`, removed once it has ended.
  let temporary: URL?
  /// Hands on a warning: what it left that couldn't be ended.
  let onWarning: @Sendable (String) -> Void
  /// Lets go of what it held while alive: the locks of the stores it could write.
  let onEnd: @Sendable () async -> Void
  /// Told once how it ended, when it ends: by itself, or stopped
  /// (docs/formats/events.md § "The builder's events" - process-ended).
  let onEnded: @Sendable (ProcessEnding) -> Void
  private let started = Date()
  /// Whether its end has been told, and whether wrappa is stopping it.
  private let endState = Mutex((told: false, stopping: false))

  init(
    name: String?, stage: Int, process: SpawnedProcess, container: Container, temporary: URL,
    onWarning: @escaping @Sendable (String) -> Void = { _ in },
    onEnd: @escaping @Sendable () async -> Void = {},
    onEnded: @escaping @Sendable (ProcessEnding) -> Void = { _ in }
  ) {
    self.name = name
    self.origin = nil
    self.stage = stage
    self.process = process
    self.container = container
    self.runner = nil
    self.temporary = temporary
    self.onWarning = onWarning
    self.onEnd = onEnd
    self.onEnded = onEnded
    // Its end is told as it happens, when it ends by itself.
    Task { [self] in
      let status = await process.exit()
      tellEnded(status: status, signal: process.endingSignal)
    }
  }

  /// Tells its end, once: stopped when wrappa was stopping it.
  private func tellEnded(status: Int32, signal: Int32?) {
    let stopped: Bool? = endState.withLock { state in
      guard !state.told else { return nil }
      state.told = true
      return state.stopping
    }
    guard let stopped else { return }
    onEnded(
      ProcessEnding(
        stopped: stopped, status: status, signal: signal,
        duration: Date().timeIntervalSince(started)))
  }

  /// Where its `START` was planned, for a command runner's: what's alive beside a later
  /// step names it so, named or not.
  package let origin: String?

  /// A command runner's process.
  package init(
    name: String?, stage: Int, runner: RunnerProcess, origin: String? = nil,
    onWarning: @escaping @Sendable (String) -> Void = { _ in },
    onEnd: @escaping @Sendable () async -> Void = {},
    onEnded: @escaping @Sendable (ProcessEnding) -> Void = { _ in }
  ) {
    self.onEnded = onEnded
    self.origin = origin
    self.name = name
    self.stage = stage
    self.process = nil
    self.container = nil
    self.runner = runner
    self.temporary = nil
    self.onWarning = onWarning
    self.onEnd = onEnd
    // Its end is told as it happens, when it ends by itself: once its work has ended and
    // its program with it (docs/formats/events.md § "The builder's events" - process-ended).
    Task { [self] in
      let status = await runner.wait()
      while runner.isAlive { await pause(0.1) }
      tellEnded(status: status, signal: nil)
    }
  }

  /// Stops it, and waits until it and what it started have ended: `SIGTERM` to it and
  /// everything in its sandbox, then, ten seconds later, `SIGKILL` of what's left
  /// (docs/wrapp/instructions/stop.md § "STOP"). One that has already ended only has
  /// what it left stopped. Returns how it ended.
  @discardableResult
  package func stop() async -> Int32 {
    guard let process, let container else {
      // One that has ended by itself ended so; one still running is stopped.
      if runner?.exitStatus == nil { endState.withLock { $0.stopping = true } }
      let status = await runner?.stop() ?? 0
      tellEnded(status: status, signal: nil)
      await finish()
      return status
    }
    // docs/formats/events.md § "The builder's events" - one that has ended by itself ended so;
    // one still running is stopped.
    if process.exitStatus == nil { endState.withLock { $0.stopping = true } }
    process.signalGroup(SIGTERM)
    container.signal(SIGTERM)
    let deadline = Date().addingTimeInterval(Container.grace)
    while Date() < deadline {
      if process.exitStatus != nil && container.members().isEmpty { break }
      await pause(0.1)
    }
    process.signalGroup(SIGKILL)
    report(await container.kill())
    let status = await process.exit()
    tellEnded(status: status, signal: process.endingSignal)
    await finish()
    return status
  }

  /// Waits for it to end by itself, then for what it left, as a `RUN`'s command's
  /// (docs/wrapp/instructions/wait.md § "WAIT"). Returns how it ended.
  package func wait() async -> Int32 {
    guard let process, let container else {
      let status = await runner?.wait() ?? 0
      tellEnded(status: status, signal: nil)
      await runner?.end(gracefully: true)
      await finish()
      return status
    }
    let status = await process.exit()
    tellEnded(status: status, signal: process.endingSignal)
    report(await container.settle())
    await finish()
    return status
  }

  /// Ends it and what it started, without waiting: for a cancelled `WAIT`.
  package func end() {
    endState.withLock { $0.stopping = true }
    if process == nil { tellEnded(status: 0, signal: nil) }
    if let process, let container { ProgramRunner.end(process, container) }
    if let runner { Task { await runner.end(gracefully: false) } }
  }

  private func report(_ left: [pid_t]) {
    guard !left.isEmpty else { return }
    onWarning(Container.leftMessage(left, of: "the process \(name ?? "started here")"))
  }

  private func finish() async {
    await process?.waitForOutput(2)
    container?.remove()
    if let temporary { try? FileManager.default.removeItem(at: temporary) }
    await onEnd()
  }
}

/// How a started process ended (docs/formats/events.md § "The builder's events" -
/// process-ended).
package struct ProcessEnding: Sendable {
  /// Whether wrappa stopped it: a `STOP`, or its stage's or the build's end.
  package var stopped: Bool
  /// Its exit status, or 128 plus the signal that ended it.
  package var status: Int32
  /// The signal that ended it, if one did.
  package var signal: Int32?
  /// How long it ran, in seconds.
  package var duration: Double
}

/// The order things came alive in a build, its processes and its mounts alike, so what's
/// alive at an end is ended newest first, whichever it is
/// (docs/wrapp/processes-and-mounts.md § "What ends them").
package enum AliveOrder {
  private static let counter = Mutex(0)

  /// The next place in the order: greater than every one given before.
  package static func next() -> Int {
    counter.withLock { count in
      count += 1
      return count
    }
  }
}

/// What's alive in a build: its started processes, newest last
/// (docs/wrapp/processes-and-mounts.md § "What ends them").
package actor ProcessTable {
  private var alive: [(order: Int, process: StartedProcess)] = []

  package init() {}

  package func add(_ process: StartedProcess) {
    alive.append((AliveOrder.next(), process))
  }

  /// Takes the newest alive process of a name out of the table, to be stopped or waited
  /// for.
  package func take(_ name: String) -> StartedProcess? {
    guard let index = alive.lastIndex(where: { $0.process.name == name }) else { return nil }
    return alive.remove(at: index).process
  }

  /// The alive process a runner runs that its `START`'s plan names so, named or not, left
  /// in the table: for programs handed to it. `occurrence` is which of those planned at
  /// that place it is, oldest first, as what's alive beside the step lists them: a
  /// `START` in a loop is planned at one place more than once.
  package func started(at origin: String, occurrence: Int) -> StartedProcess? {
    let found = alive.map(\.process).filter { $0.origin == origin }
    return found.indices.contains(occurrence) ? found[occurrence] : nil
  }

  /// Takes a process out of the table, if it's still there: for one a signal ends.
  package func remove(_ process: StartedProcess) -> Bool {
    guard let index = alive.firstIndex(where: { $0.process === process }) else { return false }
    alive.remove(at: index)
    return true
  }

  /// Where the newest process alive came alive in the build's order, of a stage's, or of
  /// any with `stage` nil.
  package func newest(stage: Int?) -> Int? {
    alive.last { stage == nil || $0.process.stage == stage }?.order
  }

  /// Stops the newest process alive, of a stage's, or of any with `stage` nil, and waits
  /// until it has ended.
  package func stopNewest(stage: Int?) async {
    guard let index = alive.lastIndex(where: { stage == nil || $0.process.stage == stage })
    else { return }
    let process = alive.remove(at: index).process
    await process.stop()
  }
}

/// What a build's steps share while it runs: what's alive, the session folder its
/// processes write to (`$TMPDIR/wrappa/sessions/<build id>/`), and the search path a
/// step's programs are found on.
package final class BuildSession: Sendable {
  package let processes = ProcessTable()
  package let folder: URL
  package let searchPath: [String]
  /// Hands on a line a started process wrote: its `AS` name, the stream, the line.
  package let onProcessOutput: @Sendable (String?, OutputStream, String) -> Void

  package init(
    folder: URL, searchPath: [String],
    onProcessOutput: @escaping @Sendable (String?, OutputStream, String) -> Void
  ) {
    self.folder = folder
    self.searchPath = searchPath
    self.onProcessOutput = onProcessOutput
  }

  /// A build's session folder, in the roots' temporary folder: where its watcher, and the
  /// next `Wrappa.init`, look for what it left.
  package static func folder(temporary: URL, build id: String) -> URL {
    temporary.appending(path: "wrappa/sessions/\(id)", directoryHint: .isDirectory)
  }
}

/// A started process's output files, written as its lines are read.
package final class ProcessOutputFiles: @unchecked Sendable {
  private let lock = NSLock()
  private let stdout: FileHandle
  private let stderr: FileHandle
  private let output: FileHandle

  package init(folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func open(_ name: String) throws -> FileHandle {
      let file = folder.appending(path: name)
      FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
      return try FileHandle(forWritingTo: file)
    }
    stdout = try open("stdout")
    stderr = try open("stderr")
    output = try open("output")
  }

  package func write(_ stream: OutputStream, _ line: String) {
    let data = Data((line + "\n").utf8)
    lock.withLock {
      (stream == .stdout ? stdout : stderr).write(data)
      output.write(data)
    }
  }

  deinit {
    try? stdout.close()
    try? stderr.close()
    try? output.close()
  }
}
