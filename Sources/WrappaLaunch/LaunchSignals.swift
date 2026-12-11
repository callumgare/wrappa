import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// What arms a watcher at launch, and so what disarms it
/// (docs/wrappfile/states-and-signals.md § "Arming a signal").
enum LaunchArmOwner: Hashable, Sendable {
  /// A signal with no parameters, by its declaration, or an `ON`'s watcher written in
  /// place: until the launch's end.
  case launch
  /// A `RUN`'s: while the step runs.
  case step(Int)
  /// A started process's: while it's alive.
  case process(pid_t)
  /// `--ready-when`'s, and a `START`'s `--fail-when`: until its first trigger.
  case once(UUID)
}

/// A `SIGNAL` as the launch reads it from its node: its parameters, its watcher (nil for
/// `MANUAL TRIGGER`), and its data's fields (docs/wrappfile/instructions.md § "SIGNAL").
struct LaunchSignalDecl: Sendable {
  struct Param: Sendable {
    var name: String
    var isProcess: Bool
    var value: JSONValue?
  }

  var name: String
  var params: [Param]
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
    params = []
    kinds = [:]
    defaults = [:]
    for child in node.body {
      switch child.keyword {
      case "PARAM":
        params.append(
          Param(
            name: child.declaredName ?? "",
            isProcess: child.json["schema"]?["wrappa:handle"]?.stringValue == "process",
            value: child.value?["value"]))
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

  /// The parameter a step gives its process: the first, of kind `process`.
  var processParam: String? {
    params.first.flatMap { $0.isProcess ? $0.name : nil }
  }
}

/// An `ON` the launch has reached: what it listens to, its `--when` and `--latest`, and
/// its body (docs/wrappfile/states-and-signals.md § "Where `ON` can be written").
struct LaunchListener: Sendable {
  enum Listens: Sendable {
    case signal(String)
    case state(String)
    case condition(JSONValue)
    case watcher
  }

  var node: LaunchNode
  var listens: Listens
  /// The key of what it hears.
  var key: String
  var when: JSONValue?
  var latest: Bool
  /// For `ON CONDITION`: whether its condition held at the last `SET`.
  var holds = false
}

/// A trigger waiting for an `ON` that heard it: triggers in the order they came, and
/// each one's `ON`s in the order they're written.
struct QueuedTrigger: Sendable {
  var key: String
  var data: JSONValue
  var listener: Int
  /// The trigger it comes from: its own number, or, for one a body's `TRIGGER` or `SET`
  /// made, the root of the trigger whose body made it. A step waits for the bodies of its
  /// own signals' triggers, and of what those bodies trigger in turn, by their roots.
  var root: Int
}

/// A `START`'s `--fail-when`, while its process is alive.
struct FailWhen: Sendable {
  var key: String
  var signal: String
  var node: LaunchNode
  var pid: pid_t
}

/// A launch's signals as it runs: the watchers armed, the signals declared, the `ON`s
/// reached, the triggers waiting and what's waiting for them.
struct LaunchSignalState: Sendable {
  var watchers = SignalWatchers<LaunchArmOwner, PlanLocation>()
  var decls: [String: LaunchSignalDecl] = [:]
  var listeners: [LaunchListener] = []
  var queue: [QueuedTrigger] = []
  /// What runs the `ON`s' bodies, one at a time, while any trigger waits.
  var bodyRunner: Task<Void, Never>?
  /// The trigger whose body is running.
  var current: QueuedTrigger?
  /// The number the next trigger queued gets.
  var nextTrigger = 0
  var polling: Task<Void, Never>?
  /// Once the launch's steps have ended: the body running is left to finish, its signals
  /// still working for it, but no trigger is queued for an `ON` any more.
  var closing = false
  /// Once the launch has ended: triggers are dropped, nothing new is heard.
  var ended = false
  /// The steps a signal can end, by number: the signals that end each, and whether
  /// it's `--done-when`'s (true) or `--fail-when`'s.
  var endings: [Int: [String: Bool]] = [:]
  /// How each step a signal ended was ended: by its `--done-when` (true), its
  /// `--fail-when`, and which signal.
  var endedBy: [Int: (done: Bool, signal: String)] = [:]
  /// Each step a registered watchable's watch failed while it ran, by number: why. The
  /// step is ended, and fails with it (docs/extensions/extension-protocol.md § "Watching").
  var watchFailures: [Int: String] = [:]
  /// The `START`s waiting for their `--ready-when`, by step: what each waits on.
  var readyWaits: [Int: UUID] = [:]
  var failWhens: [UUID: FailWhen] = [:]
}

/// A process a `START` started, alive until its `STOP`, its `WAIT`, or the launch's end:
/// its command, or the program a command runner's work started.
struct AliveProcess: Sendable {
  var name: String?
  var process: SpawnedProcess?
  /// For a `START` a command runner runs itself, its process.
  var runner: RunnerProcess?
  var pid: pid_t
  var step: Int
  var monitored: MonitoredProcess
  var node: LaunchNode
  /// The signals its `START`'s options name, whose `ON`s' bodies its `STOP` or `WAIT`
  /// waits for.
  var signals: Set<String> = []

  init(
    name: String?, process: SpawnedProcess, step: Int, monitored: MonitoredProcess,
    node: LaunchNode, signals: Set<String>
  ) {
    (self.name, self.process, self.pid, self.step) = (name, process, process.pid, step)
    (self.monitored, self.node, self.signals) = (monitored, node, signals)
  }

  init(
    name: String?, runner: RunnerProcess, pid: pid_t, step: Int, monitored: MonitoredProcess,
    node: LaunchNode, signals: Set<String>
  ) {
    (self.name, self.runner, self.pid, self.step) = (name, runner, pid, step)
    (self.monitored, self.node, self.signals) = (monitored, node, signals)
  }
}

/// The frame of what the main steps, or an `ON`'s body, run: its constants and `FOR`
/// names, the failures its `ELSE`s read, and the trigger a body hears.
struct LaunchFrame: Sendable {
  var consts: [String: JSONValue] = [:]
  var failures: [LaunchFailure] = []
  var heard: (name: String, data: JSONValue)?
}
