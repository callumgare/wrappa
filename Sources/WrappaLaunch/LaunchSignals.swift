import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// What arms a watcher at launch, and so what disarms it
/// (docs/wrapp/variables-and-signals.md § "When a signal listens").
enum LaunchArmOwner: Hashable, Sendable {
  /// A signal's, by its declaration, or an `ON`'s watcher written in
  /// place: until the launch's end.
  case launch
  /// A `RUN`'s: while the step runs.
  case step(Int)
  /// A started process's: while it's alive.
  case process(pid_t)
}

/// A `SIGNAL` as the launch reads it from its node: its watcher (nil for
/// `MANUAL TRIGGER`), and its data's fields (docs/wrapp/instructions/signal.md § "SIGNAL").
struct LaunchSignalDecl: Sendable {
  var name: String
  var watcher: JSONValue?
  var kinds: [String: JSONValue]
  var defaults: [String: JSONValue]
  var schema: JSONValue
  var at: PlanLocation

  /// Its key among the watchers and triggers.
  var key: String { LaunchSignalDecl.key(name) }

  static func key(_ name: String) -> String { "signal:" + name }

  init?(_ node: LaunchNode) {
    guard let name = node.declaredName else { return nil }
    self.name = name
    at = node.at
    schema = node.json["schema"] ?? ["type": "object"]
    kinds = [:]
    defaults = [:]
    for child in node.body {
      switch child.keyword {
      case "ON":
        let watcher = child.json["watcher"]
        if watcher?["watchable"]?.stringValue != "MANUAL TRIGGER" { self.watcher = watcher }
      case "FIELD":
        guard let field = child.declaredName else { continue }
        if let schema = child.json["schema"] { kinds[field] = schema }
        if let value = child.value?["value"] { defaults[field] = value }
      default: continue
      }
    }
  }
}

/// An `ON` the launch has reached: what it listens to, its `--when` and `--latest`, and
/// its body (docs/wrapp/variables-and-signals.md § "Where `ON` can be written").
struct LaunchListener: Sendable {
  /// Its place among the `ON`s reached.
  var id: Int
  enum Listens: Sendable {
    case signal(String)
    case `var`(String)
    case condition(JSONValue)
    case watcher
    /// An event of the code instruction whose use's `WITH` it's in, by its name.
    case event(String)
  }

  var node: LaunchNode
  var listens: Listens
  /// The key of what it hears.
  var key: String
  var when: JSONValue?
  var latest: Bool
  /// For `ON CONDITION`: whether its condition held at the last `SET`.
  var holds = false
  /// For one in a `WITH`, its statement's step, while whose process is alive it listens.
  var step: Int?
  /// For one reached in a body, the root of the trigger whose body it is.
  var root: Int?
  /// The steps whose `WITH`s it's in: its own, and those of the bodies it was reached in.
  var origins: Set<Int> = []
  /// What its body reads of where it was reached: the constants, and the failures an
  /// `ELSE` reads.
  var frame = LaunchFrame()

  /// The queue its bodies wait in.
  var strand: Int { step.map(LaunchStrand.of(step:)) ?? LaunchStrand.ons }
  /// Whether it only gives its statement commands (with `IF`s around them), which act as
  /// the trigger comes, ahead of any queue
  /// (docs/wrapp/variables-and-signals.md § "Events of a statement's own").
  var onlyCommands: Bool {
    step != nil && !node.body.isEmpty && node.body.allSatisfy(\.isOwnCommand)
  }
}

/// What a launch runs beside its other strands: its main steps, the bodies of its `ON`s,
/// one at a time, or those of one statement's `WITH`, one at a time too, so a statement in
/// a body can wait for its own.
struct LaunchStrand: Sendable {
  static let main = 0
  static let ons = 1
  /// The strand of a step's `WITH`: steps are numbered from 1.
  static func of(step: Int) -> Int { step + 1 }
  /// The step whose `WITH` a strand is.
  static func step(of strand: Int) -> Int? { strand > ons ? strand - 1 : nil }

  var queue: [QueuedTrigger] = []
  /// What runs its bodies, one at a time, while any trigger waits.
  var runner: Task<Void, Never>?
  /// The trigger whose body is running.
  var current: QueuedTrigger?
  /// The step its body is running now, which a quit spares for its grace
  /// (docs/app-runtime.md § "Quitting").
  var step: (process: SpawnedProcess, step: Int)?

  var waitingOrRunning: [QueuedTrigger] { queue + (current.map { [$0] } ?? []) }
}

/// A statement with a `WITH` holding an `ON`, from its process's start, or, for a code
/// instruction's use, from its work's
/// (docs/wrapp/syntax.md § "`WITH`: what's attached to a statement").
struct LaunchStatement: Sendable {
  var node: LaunchNode
  var step: Int
  /// Its process's; nil while it has none, which its commands act on.
  var pid: pid_t?
  /// How one of its own commands ended it: the first `STOP` or `FAIL` decides.
  var ending: StepEnding?
  /// Whether something else is ending its process (a `STOP <name>`, the launch's end, a
  /// timeout), so its own commands do nothing.
  var isBeingEnded = false
  /// Whether its process has ended, and its bodies are waited for.
  var isFinishing = false
  /// The end its own command gave a started process, going on.
  var stopping: Task<Void, Never>?

  var isDetached: Bool { node.isDetachedRun }
  static func readyKey(_ step: Int) -> String { "with:\(step):ready" }
}

/// A trigger waiting for an `ON` that heard it: triggers in the order they came, and
/// each one's `ON`s in the order they're written.
struct QueuedTrigger: Sendable {
  var key: String
  var data: JSONValue
  var listener: LaunchListener
  /// The trigger it comes from: its own number, or, for one a body's `TRIGGER` or `SET`
  /// made, the root of the trigger whose body made it. A step waits for the bodies of its
  /// own signals' triggers, and of what those bodies trigger in turn, by their roots.
  var root: Int
  /// The steps whose `WITH` heard it, or whose `WITH`'s body made the trigger it comes from.
  var origins: Set<Int> = []
}

/// A launch's signals as it runs: the watchers armed, the signals declared, the `ON`s
/// reached, the triggers waiting and what's waiting for them.
struct LaunchSignalState: Sendable {
  var watchers = SignalWatchers<LaunchArmOwner, PlanLocation>()
  var decls: [String: LaunchSignalDecl] = [:]
  /// The `ON`s listening, by the order reached.
  var listeners: [Int: LaunchListener] = [:]
  var nextListener = 0
  /// The triggers waiting, and the bodies running, by strand.
  var strands: [Int: LaunchStrand] = [:]
  /// Each statement with a `WITH` holding an `ON`, by its step.
  var statements: [Int: LaunchStatement] = [:]
  /// The number the next trigger queued gets.
  var nextTrigger = 0
  var polling: Task<Void, Never>?
  /// Once the launch's steps have ended: the body running is left to finish, its signals
  /// still working for it, but no trigger is queued for an `ON` any more.
  var closing = false
  /// Once the launch has ended: triggers are dropped, nothing new is heard.
  var ended = false
  /// Each step a registered watchable's watch failed while it ran, by number: why. The
  /// step is ended, and fails with it (docs/extensions/protocol/actions.md § "Watching").
  var watchFailures: [Int: String] = [:]
  /// The `RUN --detach`s waiting for their `READY`, by step: what each waits on.
  var readyWaits: [Int: UUID] = [:]
  /// The `RUN --detach`s waiting for their process to be ready, by their `WITH` or their runner.
  var startsWaiting: Set<Int> = []
}

/// A process a `RUN --detach` started, alive until its `STOP`, its `WAIT`, or the launch's end:
/// its command, or the program a command runner's work started.
struct AliveProcess: Sendable {
  var name: String?
  var process: SpawnedProcess?
  /// For one a command runner runs itself, its process.
  var runner: RunnerProcess?
  var pid: pid_t
  var step: Int
  var monitored: MonitoredProcess
  var node: LaunchNode
  /// Its `WITH`'s mounts, in place until it's stopped or waited for.
  var mounts: LaunchProcessMounts
  /// The signals whose watchers read it, whose `ON`s' bodies its `STOP` or `WAIT` waits
  /// for.
  var signals: Set<String> = []

  init(
    name: String?, process: SpawnedProcess, step: Int, monitored: MonitoredProcess,
    node: LaunchNode, mounts: LaunchProcessMounts
  ) {
    (self.name, self.process, self.pid, self.step) = (name, process, process.pid, step)
    (self.monitored, self.node, self.mounts) = (monitored, node, mounts)
    mounts.isTaken = true
  }

  init(
    name: String?, runner: RunnerProcess, pid: pid_t, step: Int, monitored: MonitoredProcess,
    node: LaunchNode, mounts: LaunchProcessMounts
  ) {
    (self.name, self.runner, self.pid, self.step) = (name, runner, pid, step)
    (self.monitored, self.node, self.mounts) = (monitored, node, mounts)
    mounts.isTaken = true
  }
}

/// The frame of what the main steps, or an `ON`'s body, run: its constants, its
/// `FOR`s' items, the failures its `ELSE`s read, and the trigger a body hears.
struct LaunchFrame: Sendable {
  var consts: [String: JSONValue] = [:]
  var items: [String: JSONValue] = [:]
  var failures: [LaunchFailure] = []
  var heard: JSONValue?
}
