import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// A launch's `RUN`: its command, its `${…}` worked out when reached and quoted as a
/// build's are, run by `/bin/sh -c` in the app's `Contents/`, unsandboxed, with the
/// launcher's environment plus `WRAPPA_LAUNCH`; the step ends when its command and
/// everything it started have ended (docs/wrapp/instructions/run.md § "RUN";
/// docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"; docs/isolation.md
/// § "At launch").
extension LaunchSession {
  func runCommand(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let command = try commandText(node)
    let timeout = try timeoutSeconds(node)
    try checkPrograms(node, command: command)
    let options = try stepSignals(node)
    let isWatched = !options.isEmpty || node.hearsItsProcess
    if quitSignal != nil { return .quit }
    let step = nextStep()
    let process: SpawnedProcess
    if !isWatched {
      process = try spawnPlain(node, command: command, step: step)
      running[step] = process
    } else {
      let monitored: MonitoredProcess
      (process, monitored) = try spawnKeepingOutput(node, command: command, step: step)
      running[step] = process
      do throws(LaunchFailure) {
        try armStep(options, step: step, process: monitored, at: node)
        try attach(AttachedProcess(node: node, step: step, process: monitored))
      } catch {
        endWhole(process, step: step)
        disarmStep(step, pid: process.pid)
        running[step] = nil
        throw error
      }
      // docs/wrapp/states-and-signals.md § "Arming a signal" - what's armed with it is
      // armed before it runs anything.
      process.resume()
    }
    // docs/app-runtime.md § "Quitting" - a quit lets an ON body's step finish.
    signals.strands[Self.strand]?.step = (process, step)
    defer {
      signals.strands[Self.strand]?.step = nil
      running[step] = nil
    }
    started.append(process)
    log?.line("\(node.named) started (pid \(process.pid))")
    let timer = timeout.map { seconds in
      Task {
        do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
        await self.timeOut(process, step: step, after: seconds)
      }
    }
    // docs/extensions/protocol/needs.md § "The handler's requests" - a call that's
    // cancelled (its handler answered first) has its command ended whole, as a quit ends
    // a launch's processes, before its step fails.
    // So is what its command left running once it has exited: the wait for it ends at
    // the cancel, and it's ended whole, as a quit ends it, before the step fails.
    let status = await withTaskCancellationHandler {
      let status = await process.exit()
      stopQuiet(step)
      await waitForWhatItStarted(started: [process], step: step, untilCancelled: true)
      return status
    } onCancel: {
      Task { await self.endWhole(process, step: step) }
    }
    if Task.isCancelled {
      timer?.cancel()
      endWhole(process, step: step)
      // Waited for, uncancelled, as a quit waits: TERM, then KILL after the grace.
      await Task { await self.waitForWhatItStarted(started: [process], step: step) }.value
      signals.statements[step]?.isBeingEnded = true
      if isWatched { await stepEnded(step, process, signals: Set(options.map(\.1.key))) }
      _ = takeEnding(of: step)
      // A watch it armed that failed as it was cancelled is its, and ends with it.
      signals.watchFailures[step] = nil
      log?.line("\(node.named) was cancelled: its command was ended")
      throw failure(node, "it was cancelled, so its command was ended")
    }
    timer?.cancel()
    if isWatched { await stepEnded(step, process, signals: Set(options.map(\.1.key))) }
    let ended = Self.ending(of: process, status: status)
    log?.line("\(node.named) ended: its command \(ended)")
    return try outcome(node, step: step, status: status, ended: ended, timeout: timeout)
  }

  /// What a `RUN`'s step comes to once its command has ended: the next step, a quit, or
  /// its failure.
  private func outcome(
    _ node: LaunchNode, step: Int, status: Int32, ended: String, timeout: Double?
  ) throws(LaunchFailure) -> Flow {
    let own = takeEnding(of: step)
    if quitSignal != nil { return .quit }
    if let sideFailure { throw sideFailure }
    // docs/extensions/protocol/actions.md § "Watching" - a watch it armed failed.
    if let message = signals.watchFailures.removeValue(forKey: step) {
      throw failure(node, message)
    }
    // docs/wrapp/processes-and-mounts.md § "Ending a process early" - --done-when
    // ends it as a success, --fail-when as a failure no command's status gives.
    if let (done, signal) = signals.endedBy.removeValue(forKey: step) {
      if done { return .next }
      throw failure(node, "its --fail-when signal \(signal) triggered, so it was ended")
    }
    if let own { return try flow(node, endedBy: own) }
    if let seconds = timeout, timedOut.contains(step) {
      throw failure(
        node, "its command ran past its --timeout of \(Self.shown(seconds)), so it was ended")
    }
    guard status == 0 else { throw failure(node, "its command \(ended)", exitCode: status) }
    return .next
  }

  /// A `RUN`'s command, started with no signal armed with it: its output to the launch's
  /// log, and a code instruction's call's kept for its failure's `log` too.
  private func spawnPlain(_ node: LaunchNode, command: String, step: Int)
    throws(LaunchFailure) -> SpawnedProcess
  {
    do {
      if let lines = Self.callLines {
        let log = self.log
        return try SpawnedProcess.spawn(
          "/bin/sh", arguments: node.shellArguments(command), environment: environment(step: step),
          workingDirectory: settings.app.contents
        ) { _, line in
          log?.output(line)
          lines.append(line)
        }
      }
      return try SpawnedProcess.spawn(
        "/bin/sh", arguments: node.shellArguments(command), environment: environment(step: step),
        workingDirectory: settings.app.contents, output: log?.descriptor ?? STDERR_FILENO)
    } catch {
      throw failure(node, "its command can't be started: \(error)")
    }
  }

  /// docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block" - a step ended early
  /// is ended whole: its command and what it started get SIGTERM, then SIGKILL ten
  /// seconds later. Its `--timeout` is its command's alone, so one that has exited isn't
  /// ended for what it left, nor one that exited just as its time ran out, though it's
  /// yet to be reaped: it timed out only if it was running when the SIGTERM was sent.
  private func timeOut(_ process: SpawnedProcess, step: Int, after seconds: Double) async {
    guard quitSignal == nil, process.signalGroupIfRunning(SIGTERM) else { return }
    timedOut.insert(step)
    signals.statements[step]?.isBeingEnded = true
    log?.line("step \(step) ran past its --timeout of \(Self.shown(seconds)): ending it")
    signalWhatItStarted(process, step: step, with: SIGTERM)
    try? await Task.sleep(for: .seconds(settings.quitGrace))
    guard !Task.isCancelled else { return }
    endStep(process, step: step, with: SIGKILL)
  }

  /// A duration as a `--timeout` is written: `30s`, `2.5s`.
  static func shown(_ seconds: Double) -> String {
    seconds == seconds.rounded() ? "\(Int(seconds))s" : "\(seconds)s"
  }

  /// Sends a signal to one step's command and everything it started.
  private func endStep(_ process: SpawnedProcess, step: Int, with signal: Int32) {
    process.signalGroup(signal)
    signalWhatItStarted(process, step: step, with: signal)
  }

  /// Sends a signal to what one step's command started, its own process group aside.
  private func signalWhatItStarted(_ process: SpawnedProcess, step: Int, with signal: Int32) {
    let exited: Set<pid_t> = process.exitStatus == nil ? [] : [process.pid]
    LaunchProcesses.signal(
      processes.members(step: step, roots: [process.pid], exited: exited), signal)
  }

  /// The command as the shell gets it: each `${…}` worked out now and quoted for where it
  /// stands (docs/wrapp/syntax.md § "A raw command").
  func commandText(_ node: LaunchNode) throws(LaunchFailure) -> String {
    guard let parts = node.command else { throw failure(node, "it has no command") }
    var command: [RawCommand.Part] = []
    for part in parts {
      if let text = part.stringValue {
        command.append(.text(text))
        continue
      }
      guard let read = part["read"], let quoted = part["quoted"]?.stringValue,
        let quoting = RawCommand.Quoting(rawValue: quoted)
      else { throw failure(node, "its command can't be read: \(part.jsonText)") }
      command.append(.value(try value(read, at: node), quoting: quoting))
    }
    if let problem = Self.unquotable(command) { throw failure(node, problem) }
    do {
      return try RawCommand(parts: command).shellText()
    } catch {
      throw failure(node, "\(error)")
    }
  }

  /// Why a value can't be handed to the shell where it stands, as planning says of one
  /// known when planned (docs/wrapp/syntax.md § "A raw command"): an object anywhere,
  /// a list inside quotes, of lists or objects, or with anything else in its word.
  static func unquotable(_ parts: [RawCommand.Part]) -> String? {
    for (index, part) in parts.enumerated() {
      guard case .value(let value, let quoting) = part else { continue }
      switch value {
      case .object:
        return "an object can't be read into a command: nothing says how to write it"
      case .array(let items):
        if quoting != .none {
          return "a list can't be read into a command inside the shell's quotes: outside "
            + "them, each item is a word of its own"
        }
        if items.contains(where: { $0.arrayValue != nil || $0.objectValue != nil }) {
          return "a list of lists or objects can't be read into a command"
        }
        func glued(_ neighbour: Int, atEnd: Bool) -> Bool {
          guard parts.indices.contains(neighbour) else { return false }
          guard case .text(let text) = parts[neighbour] else { return true }
          guard let character = atEnd ? text.last : text.first else { return false }
          return !character.isWhitespace
        }
        if glued(index - 1, atEnd: true) || glued(index + 1, atEnd: false) {
          return "a list is one word for each item only as a word of its own: here it's part "
            + "of a word with something else in it"
        }
      default: continue
      }
    }
    return nil
  }

  /// `--timeout`, in seconds; nil without one.
  func timeoutSeconds(_ node: LaunchNode) throws(LaunchFailure) -> Double? {
    guard let tagged = node.options("timeout").last else { return nil }
    let given = try value(tagged, at: node)
    guard let text = given.stringValue, let seconds = DurationText.seconds(text), seconds > 0
    else {
      throw failure(
        node,
        "--timeout=\(given.stringValue ?? given.jsonText): a duration is written as 30s, "
          + "90m or 1h30m")
    }
    return seconds
  }

  /// docs/app-runtime.md § "Before the first step" - a program checked as it's reached,
  /// failing the step as a program that can't be run does: those planned, and a first
  /// word or `--uses` worked out only now.
  func checkPrograms(_ node: LaunchNode, command: String) throws(LaunchFailure) {
    var uses: [String] = []
    for tagged in node.options("uses") {
      let given = try value(tagged, at: node)
      guard let name = given.stringValue else {
        throw failure(node, "--uses names a program, not \(given.kindName.withArticle)")
      }
      uses.append(name)
    }
    var programs = node.programs
    for program in WrittenProgram.used(command: command, uses: uses)
    where !programs.contains(where: { $0.name == program.name }) {
      programs.append(program)
    }
    let finder = LaunchPrograms(contents: settings.app.contents, environment: settings.environment)
    for program in programs {
      do throws(LaunchFailure) {
        try finder.check(program)
      } catch {
        throw failure(node, error.message)
      }
    }
  }
}
