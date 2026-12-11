import Darwin
import Foundation
import WrappaCoreInstructions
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
  /// How long a handler it starts has to answer `hello`: ten seconds
  /// (docs/extensions/extension-protocol.md § "Messages").
  package var helloLimit: Duration = .seconds(10)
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
  /// The core modules' handlers the launcher has, which a plan's core handlers are served
  /// from (docs/extensions/executable-handlers.md § "In a launch").
  package var coreHandlers = CoreHandlerTable([])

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
  let ui: any LaunchUI
  let processes: LaunchProcesses
  var log: LaunchLog?
  /// The signal the launcher was sent to quit, once it has been.
  var quitSignal: Int32?
  /// Whether a quit's wait is over, so what's left is killed.
  var killing = false
  /// Whether a quit spares the step an `ON`'s body is running: until its grace is over.
  var sparing = true
  /// The programs the launch started itself, each in a session of its own.
  var started: [SpawnedProcess] = []
  /// The programs each step's core module work started, served in-process: roots of the
  /// launch's processes as `started`'s are.
  var coreRoots: [CoreProgramRoots] = []
  /// The launch's windows on screen, when there's a window source.
  private var windows: LaunchWindows?
  /// Whether a window of the launch has appeared: after it, the launch's end shows no
  /// error window.
  var windowSeen = false
  /// Reading the windows until the first of the launch's appears.
  var watching: Task<Void, Never>?
  /// The launch's session folder and the stores it locked, held until the launch has
  /// ended, its error window dismissed included, whichever way it failed.
  var sessionFolder: LaunchSessionFolder?
  /// The launch's states, which its steps and its `ON`s' bodies share.
  var states: [String: JSONValue] = [:]
  /// The main steps' constants, `FOR` names and failures, and the `ON` body's running.
  var mainFrame = LaunchFrame()
  var bodyFrame = LaunchFrame()
  /// What runs: the main steps (0), or an `ON`'s body (1), beside them.
  @TaskLocal static var strand = 0
  /// While a code instruction's call runs: where its commands' last lines are kept, for
  /// a failure's `log`.
  @TaskLocal static var callLines: CallLines?
  /// The launch's signals, `ON`s and triggers as it runs.
  var signals = LaunchSignalState()
  /// The processes `START` started, oldest first, until their `STOP`, their `WAIT` or the
  /// launch's end; and each named one, by its name, whose fields are read after it ends.
  var alive: [AliveProcess] = []
  /// The mounts of registered types a `MOUNT` placed, oldest first, until their `UNMOUNT`
  /// or the launch's end.
  var mounted: [LaunchTypeMount] = []
  /// The registered watchables' watches started, each waited for as the launch ends.
  var handlerWatches: [HandlerWatch] = []
  var startedByName: [String: MonitoredProcess] = [:]
  /// The commands of the steps running now, the main steps' and a body's, by number,
  /// which a signal, or the launch's failure, ends.
  var running: [Int: SpawnedProcess] = [:]
  /// The process of each `RUN` a command runner runs as one, by step, while it runs.
  var runnerSteps: [Int: RunnerProcess] = [:]
  /// What each runner's `RUN` step handed to a started process, by step, while it runs:
  /// what's left alone when the step is ended early.
  var handedSteps: [Int: LaunchHanded] = [:]
  /// The step an `ON`'s body is running now, which a quit spares for its grace
  /// (docs/app-runtime.md § "Quitting").
  var bodyStep: (process: SpawnedProcess, step: Int)?
  /// What failed the launch beside its steps: an `ON`'s body, a `START`'s `--fail-when`, a
  /// watcher's data.
  var sideFailure: LaunchFailure?
  /// What a block's values read as it runs, as the strand running sees them:
  /// docs/execution-model.md § "When a value is known".
  var scope: LaunchScope {
    get {
      let frame = Self.strand == 0 ? mainFrame : bodyFrame
      var scope = LaunchScope(states: states, stores: stores)
      scope.consts = frame.consts
      scope.failures = frame.failures
      scope.heard = frame.heard
      scope.processes = startedByName
      return scope
    }
    set {
      states = newValue.states
      let frame = LaunchFrame(
        consts: newValue.consts, failures: newValue.failures, heard: newValue.heard)
      if Self.strand == 0 { mainFrame = frame } else { bodyFrame = frame }
    }
  }
  /// How many steps of the block have started a command, the last one's number naming it
  /// in `WRAPPA_LAUNCH`.
  var stepsStarted = 0
  /// The steps whose `--timeout` ended them, by number.
  var timedOut: Set<Int> = []
  var stores: LaunchStores?
  /// The execute steps' work going on, by step number, which a quit ends.
  var handlerWork: [Int: Task<Void, any Error>] = [:]
  /// What core modules' work asked to run at the launch's end, in the order asked.
  var launchClosers: [(key: String, body: @Sendable () async -> Void)] = []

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
    signals.queue = []
    for work in handlerWork.values { work.cancel() }
    if let body = bodyStep {
      log?.line("letting the ON body's step (step \(body.step)) finish")
    }
    end(with: signal, sparingTheBody: true)
    let grace = settings.quitGrace
    Task {
      try? await Task.sleep(for: .seconds(grace))
      await self.afterTheQuitsGrace()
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
    recoverSetAsides()
    switch launch {
    case .program(let path, let arguments):
      return try await runProgram(path, arguments: arguments)
    case .steps(let steps, let states, let signals):
      return try await runSteps(steps, states: states, signals: signals)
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

  // MARK: Windows

  /// docs/app-runtime.md § "Launching", step 1 and 4 - the loading window stays up until
  /// the launch's first window appears, however far down its owner is. The windows are
  /// read every 100 ms from the first program's start until then
  /// (docs/implementation-notes.md § "The launcher's windows").
  func watchForTheFirstWindow() {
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
  /// A core module's programs count too: Wine's programs, say, whose own environment
  /// Wine overwrites, so their `WRAPPA_LAUNCH` can't be read
  /// (docs/implementation-notes.md § "Finding a launch's processes").
  func rootsAndExited() -> (roots: [pid_t], exited: Set<pid_t>) {
    let programs = coreRoots.flatMap(\.roots)
    let exited = coreRoots.reduce(into: Set<pid_t>()) { $0.formUnion($1.exited) }
    return (
      started.map(\.pid) + programs,
      Set(started.filter { $0.exitStatus != nil }.map(\.pid)).union(exited)
    )
  }

  /// A step's `LaunchHanded`, its handler's pid and its core module's programs, which
  /// the launch keeps as roots of its processes.
  func forStep(_ number: Int) -> (LaunchHanded, Locked<pid_t?>, CoreProgramRoots) {
    let step = LaunchHanded.forStep(number, processes)
    coreRoots.append(step.2)
    return step
  }

  /// The launcher's environment, plus `WRAPPA_LAUNCH` naming the launch and the step.
  func environment(step: Int) -> [String: String] {
    var environment = settings.environment
    environment[LaunchProcesses.variable] = processes.marker(step: step)
    return environment
  }

}
