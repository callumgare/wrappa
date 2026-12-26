import Darwin
import Foundation
import WrappaExecutor

// Ending a launch's processes: a quit, a step's wait for what it started, a failure
// (docs/app-runtime.md § "Quitting", § "The launch's processes").
extension LaunchSession {
  /// docs/app-runtime.md § "Quitting" - once the grace is over, what's left is killed, but
  /// each `ON` body's step still running, which was spared, is sent SIGTERM, and killed
  /// after a grace of its own.
  func afterTheQuitsGrace() async {
    sparing = false
    // A body's step is running while its command is, or what the command started.
    let bodies = bodySteps.map { (body: $0, members: bodyMembers($0)) }
      .filter { !$0.members.isEmpty }
    guard !bodies.isEmpty else {
      killWhatsLeft()
      return
    }
    killing = true
    let spared = bodies.reduce(into: Set<pid_t>()) { $0.formUnion($1.members) }
    LaunchProcesses.signal(membersNow().filter { !spared.contains($0) }, SIGKILL)
    for program in started where !bodies.contains(where: { $0.body.process === program }) {
      program.signalGroup(SIGKILL)
    }
    killing = false
    for (body, members) in bodies {
      log?.line(
        "the ON body's step (step \(body.step)) is still running \(Int(settings.quitGrace)) s "
          + "after the quit: ending it")
      body.process.signalGroup(SIGTERM)
      LaunchProcesses.signal(Array(members), SIGTERM)
    }
    try? await Task.sleep(for: .seconds(settings.quitGrace))
    killWhatsLeft()
  }

  /// The processes of the step an `ON`'s body is running.
  func bodyMembers(_ body: (process: SpawnedProcess, step: Int)) -> Set<pid_t> {
    let exited: Set<pid_t> = body.process.exitStatus == nil ? [] : [body.process.pid]
    return Set(processes.members(step: body.step, roots: [body.process.pid], exited: exited))
      .union(body.process.exitStatus == nil ? [body.process.pid] : [])
  }

  // MARK: Ending

  /// docs/app-runtime.md § "The launch's processes" - a step, or the one program, ends
  /// when its command and everything it started have ended. Nothing is stopped: what's
  /// left is ended only by a quit. Two looks in a row finding nothing end the wait, as a
  /// process that's forking may be between its parent and its child: one look may list
  /// the processes before the child is made and read the parent once it has exited, but
  /// the child is there before the parent exits, so a look that starts after the first
  /// ends finds it. The second is a moment after the first, not 100 ms
  /// (docs/internals/sandbox-and-processes.md § "Finding a launch's processes"). While something's
  /// left, it's looked for again sooner at first, as most of what a command leaves is
  /// ending with it.
  /// With `untilTheEnd`, a quit or a failure beside the steps ends the wait too; with
  /// `untilCancelled`, its task's being cancelled (a call cancelled), whose caller ends
  /// what's left. Without, a cancelled task still waits, and never spins: a sleep it can't
  /// take is taken on a task of its own.
  func waitForWhatItStarted(
    started programs: [SpawnedProcess], step: Int? = nil, untilTheEnd: Bool = false,
    untilCancelled: Bool = false, leaving handed: LaunchHanded? = nil
  ) async {
    var confirming = false
    var said = false
    var pause = 20
    func pausing(_ milliseconds: Int) async {
      if Task.isCancelled {
        await Task { try? await Task.sleep(for: .milliseconds(milliseconds)) }.value
      } else {
        try? await Task.sleep(for: .milliseconds(milliseconds))
      }
    }
    while true {
      if untilTheEnd && (quitSignal != nil || sideFailure != nil) { return }
      if untilCancelled && Task.isCancelled { return }
      // docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs"
      // - what a command runner handed to a started process is left to it.
      let members = processes.members(
        step: step, roots: programs.map(\.pid),
        exited: Set(programs.filter { $0.exitStatus != nil }.map(\.pid)))
      let left = handed?.own(of: members) ?? members
      if left.isEmpty {
        if confirming { return }
        confirming = true
        await pausing(10)
        continue
      }
      confirming = false
      if killing && !(sparing && bodySteps.contains { $0.step == step }) {
        LaunchProcesses.signal(left, SIGKILL)
      }
      if !said {
        said = true
        log?.line(
          "waiting for what it started: pid \(left.map(String.init).joined(separator: ", "))")
      }
      await pausing(pause)
      pause = min(pause * 2, 250)
    }
  }

  /// Sends `signal` to every process of the launch; while a quit's grace spares it, not
  /// to the steps `ON`s' bodies are running (docs/app-runtime.md § "Quitting").
  func end(with signal: Int32, sparingTheBody: Bool = false) {
    let spared =
      sparingTheBody
      ? bodySteps.reduce(into: Set<pid_t>()) { $0.formUnion(bodyMembers($1)) } : []
    for program in started where !spared.contains(program.pid) { program.signalGroup(signal) }
    LaunchProcesses.signal(membersNow().filter { !spared.contains($0) }, signal)
  }

  /// The launch's processes alive now: what it started, and what that started.
  func membersNow() -> [pid_t] {
    let (roots, exited) = rootsAndExited()
    return processes.members(roots: roots, exited: exited)
  }

  /// A quit's wait is over: what's left is killed, now and whenever it's found until the
  /// launch has ended.
  func killWhatsLeft() {
    guard !killing else { return }
    killing = true
    let left = membersNow()
    let programs = started.filter { $0.exitStatus == nil }
    guard !left.isEmpty || !programs.isEmpty else { return }
    log?.line(
      "still running \(Int(settings.quitGrace)) s after the quit: killing what's left")
    end(with: SIGKILL)
  }

  /// A failure before or during the launch: logged, and shown in the error window
  /// unless the person quit (docs/app-runtime.md § "The error window").
  func failed(_ failure: LaunchFailure) async -> LaunchOutcome {
    log?.line("the launch failed: \(failure.message)")
    if quitSignal != nil { return LaunchOutcome(exitStatus: 0, failure: failure, wasQuit: true) }
    guard await ui.showError(failure, log: log?.file) else {
      return quitBeforeTheErrorWindow(failure)
    }
    return LaunchOutcome(exitStatus: failure.exitCode ?? 1, failure: failure)
  }

  /// The person quit before the error window could be shown, their quit not yet reaching
  /// the session: it's a quit all the same, as it would have been a moment earlier
  /// (docs/app-runtime.md § "When a launch ends" - quit by the person, 0).
  func quitBeforeTheErrorWindow(_ failure: LaunchFailure?) -> LaunchOutcome {
    log?.line("quit before the error window was shown")
    return LaunchOutcome(exitStatus: 0, failure: failure, wasQuit: true)
  }

  /// A step a signal ends: its command and what it started get SIGTERM, then SIGKILL after
  /// the grace (docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block").
  func endRunningStep(_ step: Int) {
    if let runner = runnerSteps[step] {
      log?.line("step \(step) is ended by its signal")
      Task { await runner.end(gracefully: true) }
      return
    }
    guard let process = running[step] else { return }
    log?.line("step \(step) is ended by its signal")
    endWhole(process, step: step)
  }

  /// Ends a step's command and what it started: SIGTERM, then SIGKILL after the grace
  /// to what's left.
  func endWhole(_ process: SpawnedProcess, step: Int) {
    signalWhole(process, step: step, SIGTERM)
    let grace = settings.quitGrace
    Task {
      try? await Task.sleep(for: .seconds(grace))
      self.signalWhole(process, step: step, SIGKILL)
    }
  }

  func signalWhole(_ process: SpawnedProcess, step: Int, _ signal: Int32) {
    process.signalGroup(signal)
    let exited: Set<pid_t> = process.exitStatus == nil ? [] : [process.pid]
    LaunchProcesses.signal(
      processes.members(step: step, roots: [process.pid], exited: exited), signal)
  }
}
