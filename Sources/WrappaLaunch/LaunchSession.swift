import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime
import WrappaValues

/// What a launch is given: the app, where it's found, the launcher's environment.
package struct LaunchSettings: Sendable {
  package var app: LaunchApp
  package var roots: Roots
  /// The launcher's own environment, which each process the launch starts gets, plus
  /// `WRAPPA_LAUNCH` (docs/app-runtime.md § "The launch's processes").
  package var environment: [String: String]
  /// How long a quit waits before it kills what's left: ten seconds
  /// (docs/app-runtime.md § "Quitting").
  package var quitGrace: Double = 10
  /// The launch's id, a new UUID for each launch.
  package var id = UUID().uuidString.lowercased()
  /// The responsible-pid lookup (docs/implementation-notes.md § "The launcher's windows").
  package var responsible: ResponsibleProcess? = ResponsibleProcess.find()
  /// What keeps App Nap off while the launch runs.
  package var activities: any ActivityHolder = ProcessActivities()
  /// Where the windows on screen are read from, to see the launch's first: the window
  /// server's list in an app, none headless, where no window ever appears
  /// (docs/implementation-notes.md § "Running the launcher headless").
  package var windows: (any WindowSource)?
  /// How often the windows are read while the loading window waits for the first
  /// (docs/implementation-notes.md § "The launcher's windows").
  package var windowPoll: Duration = .milliseconds(100)

  package init(app: LaunchApp, roots: Roots, environment: [String: String]) {
    self.app = app
    self.roots = roots
    self.environment = environment
  }
}

/// One launch, from the launcher's start to its end: it reads the launch, makes what it
/// needs, runs it, and ends it when the person quits (docs/app-runtime.md § "Launching").
/// It tells its UI what to show, and never calls AppKit itself.
package actor LaunchSession {
  package let settings: LaunchSettings
  private let ui: any LaunchUI
  private let processes: LaunchProcesses
  private var log: LaunchLog?
  /// The signal the launcher was sent to quit, once it has been.
  private var quitSignal: Int32?
  /// Whether a quit's wait is over, so what's left is killed.
  private var killing = false
  /// The programs the launch started itself, each in a session of its own.
  private var started: [SpawnedProcess] = []
  /// The launch's windows on screen, when there's a window source.
  private var windows: LaunchWindows?
  /// Whether a window of the launch has appeared: after it, the launch's end shows no
  /// error window.
  private var windowSeen = false
  /// Reading the windows until the first of the launch's appears.
  private var watching: Task<Void, Never>?
  /// The launch's session folder and the stores it locked, held until the launch has
  /// ended, its error window dismissed included, whichever way it failed.
  private var sessionFolder: LaunchSessionFolder?
  private var stores: LaunchStores?

  package init(_ settings: LaunchSettings, ui: any LaunchUI) {
    self.settings = settings
    self.ui = ui
    processes = LaunchProcesses(launch: settings.id, responsible: settings.responsible)
    windows = settings.windows.map { LaunchWindows(source: $0) }
  }

  /// The launch's log, once it's open.
  package var logFile: URL? { log?.file }

  /// Runs the launch to its end and says how it ended; the launcher then exits with its
  /// status.
  package func run() async -> LaunchOutcome {
    // docs/app-runtime.md § "The Dock" - App Nap is kept off for as long as it runs.
    let activity = settings.activities.begin(
      .launch, reason: "\(settings.app.name) is running its launch")
    defer { settings.activities.end(activity) }
    // The log is open before the first await, so a quit while the loading window is
    // being shown is logged.
    let log = LaunchLog.open(
      in: settings.roots.home.appending(
        path: "Library/Logs/wrappa/\(settings.app.id)", directoryHint: .isDirectory))
    self.log = log
    log.line("launching \(settings.app.name) (\(settings.app.id)), launch \(settings.id)")
    await ui.showLoading()
    let outcome: LaunchOutcome
    do {
      outcome = try await launch()
    } catch {
      outcome = await failed(error)
    }
    // docs/app-runtime.md § "Before the first step" - the session and the stores' locks
    // end with the launch: once its error window, if any, is dismissed, so another launch
    // waiting for a lock doesn't start while this one's failure is still on screen.
    stores?.release()
    stores = nil
    sessionFolder?.remove()
    sessionFolder = nil
    log.line("the launch ended: exit status \(outcome.exitStatus)")
    await ui.finished(outcome)
    return outcome
  }

  /// The programs the launch has started itself, by pid, oldest first.
  package var programs: [pid_t] { started.map(\.pid) }

  /// The newest process of the launch with a window on screen, for the UI to hand the
  /// front to when the app is clicked in the Dock or chosen with ⌘-Tab; nil with none,
  /// when the UI brings forward its own window, if one is showing
  /// (docs/app-runtime.md § "The Dock").
  package func newestWindowOwner() -> pid_t? {
    guard var windows else { return nil }
    let (roots, exited) = rootsAndExited()
    let owner = windows.newestOwner { processes.isMember($0, roots: roots, exited: exited) }
    self.windows = windows
    return owner
  }

  /// Quits the launch, as the person asked with `signal`: it's sent to every process of
  /// the launch, and ten seconds later whatever is left is killed
  /// (docs/app-runtime.md § "Quitting"). A quit isn't a failure.
  package func quit(signal: Int32 = SIGTERM) {
    guard quitSignal == nil else { return }
    quitSignal = signal
    log?.line("quit (\(Self.name(of: signal))): ending the launch's processes")
    end(with: signal)
    let grace = settings.quitGrace
    Task {
      try? await Task.sleep(for: .seconds(grace))
      self.killWhatsLeft()
    }
  }

  // MARK: The launch

  /// docs/app-runtime.md § "Before the first step", then the launch itself.
  private func launch() async throws(LaunchFailure) -> LaunchOutcome {
    let document = try LaunchDocument.read(contents: settings.app.contents)
    try makeSettingsFolder()
    guard let launch = document.launch else {
      throw LaunchFailure(
        "this app records no launch: it runs another executable (APP --executable), and "
          + "wrappa's launcher was run in its place")
    }
    // docs/app-runtime.md § "Before the first step" - the session, then the stores the
    // launch reads, made or checked and locked, whatever the launch's form; both end
    // with the launch, which `run` lets go of.
    let session = try openSessionFolder()
    sessionFolder = session
    guard
      let stores = try await LaunchStores.open(
        document.stores, app: settings.app.id, roots: settings.roots, session: session.id,
        log: log, quitting: { await self.isQuitting })
    else { return LaunchOutcome(exitStatus: 0, wasQuit: true) }
    self.stores = stores
    switch launch {
    case .program(let path, let arguments):
      return try await runProgram(path, arguments: arguments)
    case .steps:
      throw LaunchFailure("this launcher can't run a LAUNCH block yet")
    }
  }

  /// docs/app-runtime.md § "The person's files" - `wrapp-settings/` is made at every
  /// launch, empty if it isn't there.
  private func makeSettingsFolder() throws(LaunchFailure) {
    let folder = settings.roots.applicationSupport.appending(
      path: "\(settings.app.id)/wrapp-settings", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
      throw LaunchFailure(
        "can't make \(folder.path(percentEncoded: false)): \(error.localizedDescription)")
    }
  }

  /// Whether the person has quit.
  var isQuitting: Bool { quitSignal != nil }

  /// docs/wrappfile/stores.md § "Where each lives" - the launch's session folder, named by
  /// its id, the app's abandoned ones removed first.
  private func openSessionFolder() throws(LaunchFailure) -> LaunchSessionFolder {
    do {
      return try LaunchSessionFolder(app: settings.app.id, roots: settings.roots, id: settings.id)
    } catch {
      throw LaunchFailure("can't make the launch's session folder: \(error)")
    }
  }

  /// A launch of one program: it's checked, started in `Contents/` with its arguments,
  /// and waited for, with everything it started (docs/app-runtime.md § "Launching").
  private func runProgram(_ path: String, arguments: [JSONValue]) async throws(LaunchFailure)
    -> LaunchOutcome
  {
    let executable = try checkedProgram(path)
    var words: [String] = []
    for (index, argument) in arguments.enumerated() {
      words.append(try text(of: argument, number: index + 1))
    }
    if quitSignal != nil { return LaunchOutcome(exitStatus: 0, wasQuit: true) }
    let program: SpawnedProcess
    do {
      program = try SpawnedProcess.spawn(
        executable.path(percentEncoded: false), arguments: words,
        environment: environment(step: 1), workingDirectory: settings.app.contents,
        output: log?.descriptor ?? STDERR_FILENO)
    } catch {
      throw LaunchFailure("the program \(path) can't be run: \(error)")
    }
    started.append(program)
    log?.line("started the program \(path) (pid \(program.pid))")
    watchForTheFirstWindow()
    let status = await program.exit()
    let ended = Self.ending(of: program, status: status)
    log?.line("the program \(path) \(ended)")
    await waitForWhatItStarted(started: [program])
    watching?.cancel()
    if quitSignal != nil { return LaunchOutcome(exitStatus: 0, wasQuit: true) }
    let failure =
      status == 0
      ? nil
      : LaunchFailure("its program \(path) \(ended)", exitCode: status)
    // docs/app-runtime.md § "Launching" - one that ends after its window appeared is
    // logged and shows nothing.
    if windowSeen { return LaunchOutcome(exitStatus: status, failure: failure) }
    // docs/app-runtime.md § "Launching" - a launch that ends before any window appeared
    // gets the error window, whatever it ended with, an exit status of 0 included. A
    // headless launch never sees a window.
    let report = LaunchFailure(
      "\(settings.app.name) ended before it opened a window: its program \(path) \(ended)",
      exitCode: status)
    // The launch has ended by now: a quit while the error window is up only dismisses
    // it (docs/app-runtime.md § "The loading and error windows" - the launcher exits once
    // it's dismissed, however it is), and the exit status stays the program's.
    guard await ui.showError(report, log: log?.file) else {
      return quitBeforeTheErrorWindow(nil)
    }
    return LaunchOutcome(exitStatus: status, failure: status == 0 ? nil : report)
  }

  /// The program's file: at its place under `Contents/`, or its absolute path, checked to
  /// be there and runnable (docs/app-runtime.md § "Launching").
  private func checkedProgram(_ path: String) throws(LaunchFailure) -> URL {
    let outside = path.hasPrefix("/")
    let executable =
      outside ? URL(fileURLWithPath: path) : settings.app.contents.appending(path: path)
    let file = executable.path(percentEncoded: false)
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: file, isDirectory: &isFolder) else {
      throw LaunchFailure(
        "the program \(path) isn't \(outside ? "on this Mac" : "in the app"), so it can't be run")
    }
    guard !isFolder.boolValue, access(file, X_OK) == 0 else {
      throw LaunchFailure("the program \(path) can't be run: it isn't an executable file")
    }
    return executable
  }

  /// An argument as text: a value written as text, or an expression worked out on this
  /// Mac (docs/wrappfile/instructions.md § "LAUNCH").
  private func text(of argument: JSONValue, number: Int) throws(LaunchFailure) -> String {
    let at = PlanLocation(file: "launch.json", line: 0, column: 0)
    do throws(ValueProblem) {
      let value: JSONValue
      if let known = argument["value"] {
        value = known
      } else if let expression = argument["expression"] {
        value = try TaggedValues.evaluate(expression, at: at) { Self.read($0) }
      } else {
        throw ValueProblem(check: "wrong-kind", message: "it isn't a tagged value", at: at)
      }
      return try ValueText.text(of: value, at: at)
    } catch {
      throw LaunchFailure("the program's argument \(number) can't be worked out: \(error.message)")
    }
  }

  // MARK: Windows

  /// docs/app-runtime.md § "Launching", step 1 and 4 - the loading window stays up until
  /// the launch's first window appears, however far down its owner is. The windows are
  /// read every 100 ms from the first program's start until then
  /// (docs/implementation-notes.md § "The launcher's windows").
  private func watchForTheFirstWindow() {
    guard windows != nil, watching == nil, !windowSeen else { return }
    let poll = settings.windowPoll
    watching = Task { await self.readWindows(every: poll) }
  }

  private func readWindows(every poll: Duration) async {
    while !Task.isCancelled, !windowSeen, quitSignal == nil {
      if let owner = launchWindowOwners().first {
        // Set before the UI is told, so a launch ending meanwhile shows no error window.
        windowSeen = true
        log?.line("a window of the launch appeared (pid \(owner))")
        await ui.windowAppeared(owner: owner)
        return
      }
      try? await Task.sleep(for: poll)
    }
  }

  /// The owners of the launch's windows on screen, front to back.
  private func launchWindowOwners() -> [pid_t] {
    guard var windows else { return [] }
    let (roots, exited) = rootsAndExited()
    let owners = windows.owners { processes.isMember($0, roots: roots, exited: exited) }
    self.windows = windows
    return owners
  }

  /// The programs the launch started, and those of them that have exited and been reaped.
  private func rootsAndExited() -> (roots: [pid_t], exited: Set<pid_t>) {
    (started.map(\.pid), Set(started.filter { $0.exitStatus != nil }.map(\.pid)))
  }

  /// The launcher's environment, plus `WRAPPA_LAUNCH` naming the launch and the step.
  private func environment(step: Int) -> [String: String] {
    var environment = settings.environment
    environment[LaunchProcesses.variable] = processes.marker(step: step)
    return environment
  }

  // MARK: Ending

  /// docs/app-runtime.md § "The launch's processes" - a step, or the one program, ends
  /// when its command and everything it started have ended. Nothing is stopped: what's
  /// left is ended only by a quit. Two looks in a row finding nothing end the wait, as a
  /// process that's forking may be between its parent and its child.
  private func waitForWhatItStarted(started programs: [SpawnedProcess]) async {
    var empty = 0
    var said = false
    while empty < 2 {
      let left = processes.members(
        roots: programs.map(\.pid),
        exited: Set(programs.filter { $0.exitStatus != nil }.map(\.pid)))
      if left.isEmpty {
        empty += 1
      } else {
        empty = 0
        if killing { LaunchProcesses.signal(left, SIGKILL) }
        if !said {
          said = true
          log?.line(
            "waiting for what it started: pid \(left.map(String.init).joined(separator: ", "))")
        }
      }
      try? await Task.sleep(for: .milliseconds(left.isEmpty ? 100 : 250))
    }
  }

  /// Sends `signal` to every process of the launch.
  private func end(with signal: Int32) {
    for program in started { program.signalGroup(signal) }
    LaunchProcesses.signal(membersNow(), signal)
  }

  /// The launch's processes alive now: what it started, and what that started.
  private func membersNow() -> [pid_t] {
    let (roots, exited) = rootsAndExited()
    return processes.members(roots: roots, exited: exited)
  }

  /// A quit's wait is over: what's left is killed, now and whenever it's found until the
  /// launch has ended.
  private func killWhatsLeft() {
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
  /// unless the person quit (docs/app-runtime.md § "The loading and error windows").
  private func failed(_ failure: LaunchFailure) async -> LaunchOutcome {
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
  private func quitBeforeTheErrorWindow(_ failure: LaunchFailure?) -> LaunchOutcome {
    log?.line("quit before the error window was shown")
    return LaunchOutcome(exitStatus: 0, failure: failure, wasQuit: true)
  }
}
