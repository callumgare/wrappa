import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// A launch's `RUN`: its command, its `${…}` worked out when reached and quoted as a
/// build's are, run by `/bin/sh -c` in the app's `Contents/`, unsandboxed, with the
/// launcher's environment plus `WRAPPA_LAUNCH`; the step ends when its command and
/// everything it started have ended (docs/wrappfile/instructions.md § "RUN";
/// docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block"; docs/isolation.md
/// § "At launch").
extension LaunchSession {
  func runCommand(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let command = try commandText(node)
    let timeout = try timeoutSeconds(node)
    try checkPrograms(node, command: command)
    if quitSignal != nil { return .quit }
    stepsStarted += 1
    let step = stepsStarted
    let process: SpawnedProcess
    do {
      process = try SpawnedProcess.spawn(
        "/bin/sh", arguments: ["-c", command], environment: environment(step: step),
        workingDirectory: settings.app.contents, output: log?.descriptor ?? STDERR_FILENO)
    } catch {
      throw failure(node, "its command can't be started: \(error)")
    }
    started.append(process)
    log?.line("\(node.named) started (pid \(process.pid))")
    watchForTheFirstWindow()
    let timer = timeout.map { seconds in
      Task {
        do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
        await self.timeOut(process, step: step, after: seconds)
      }
    }
    let status = await process.exit()
    await waitForWhatItStarted(started: [process], step: step)
    timer?.cancel()
    let ended = Self.ending(of: process, status: status)
    log?.line("\(node.named) ended: its command \(ended)")
    if quitSignal != nil { return .quit }
    if let seconds = timeout, timedOut.contains(step) {
      let shown = seconds == seconds.rounded() ? "\(Int(seconds))s" : "\(seconds)s"
      throw failure(node, "its command ran past its --timeout of \(shown), so it was ended")
    }
    guard status == 0 else { throw failure(node, "its command \(ended)", exitCode: status) }
    return .next
  }

  /// docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block" - a step ended early
  /// is ended whole: its command and what it started get SIGTERM, then SIGKILL ten
  /// seconds later. Its `--timeout` is its command's alone, so one that has exited isn't
  /// ended for what it left.
  private func timeOut(_ process: SpawnedProcess, step: Int, after seconds: Double) async {
    guard process.exitStatus == nil, quitSignal == nil else { return }
    timedOut.insert(step)
    log?.line("step \(step) ran past its --timeout of \(seconds) s: ending it")
    endStep(process, step: step, with: SIGTERM)
    try? await Task.sleep(for: .seconds(settings.quitGrace))
    guard !Task.isCancelled else { return }
    endStep(process, step: step, with: SIGKILL)
  }

  /// Sends a signal to one step's command and everything it started.
  private func endStep(_ process: SpawnedProcess, step: Int, with signal: Int32) {
    process.signalGroup(signal)
    let exited: Set<pid_t> = process.exitStatus == nil ? [] : [process.pid]
    LaunchProcesses.signal(
      processes.members(step: step, roots: [process.pid], exited: exited), signal)
  }

  /// The command as the shell gets it: each `${…}` worked out now and quoted for where it
  /// stands (docs/wrappfile/syntax.md § "A raw command").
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
  /// known when planned (docs/wrappfile/syntax.md § "A raw command"): an object anywhere,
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
  private func timeoutSeconds(_ node: LaunchNode) throws(LaunchFailure) -> Double? {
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
  private func checkPrograms(_ node: LaunchNode, command: String) throws(LaunchFailure) {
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
