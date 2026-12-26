import WrappaExtensionKit
import WrappaSyntax

/// A signal in the plan, which whoever runs the build can follow by its name: its data's
/// schema, and its triggers that follow the run order
/// (docs/formats/plan.md § "Its schema" - `signals`).
public struct PlannedSignal: Sendable, Hashable {
  /// Its name as the target's `.wap` file names it, a module's with its namespace.
  public var name: String
  /// Its data's schema: `{"type": "object", "properties": {…}, "required": […]}`.
  public var schema: JSONValue
  /// The triggers that follow the run order, in order; nil for a signal whose triggers
  /// are known only as the build runs (a watcher's).
  public var triggers: [PlannedTrigger]?
  /// Which declaration it is: two signals can share a name in sibling stages.
  package var key: String
  /// Its watcher; nil for `MANUAL TRIGGER`.
  package var watcher: PlannedWatcher?
  /// Each field's kind, for converting what a watcher finds (a regex group is text until
  /// its `FIELD` says otherwise), and each `FIELD`'s default.
  package var fieldKinds: [String: JSONValue] = [:]
  package var fieldDefaults: [String: JSONValue] = [:]

  var json: JSONValue {
    [
      "name": .string(name), "schema": schema,
      "triggers": triggers.map { .array($0.map(\.json)) } ?? .null,
    ]
  }
}

/// A trigger that follows the run order: a `TRIGGER` between steps, or one an `ON` makes
/// at a `SET` or on hearing one (docs/formats/plan.md § "Its schema").
public struct PlannedTrigger: Sendable, Hashable {
  /// The signal's name, as `PlannedSignal.name` gives it.
  public var signal: String
  /// Its data: every field, defaults filled in.
  public var data: JSONValue
  /// The number of the last step the build starts before it's reported, `0` before the
  /// first: a `TRIGGER` isn't counted among the steps.
  public var afterStep: Int
  /// The run of the last step the build starts before it's reported, nil before the first
  /// (docs/formats/plan.md § "Its schema" - `after-step`).
  package var afterStepRun: Int?
  /// Where the `TRIGGER` that makes it is written.
  public var at: SourceLocation
  /// The custom instructions it was expanded from, outermost first.
  public var via: [String] = []
  /// The signal's declaration.
  package var key: String
  /// For one an `ON` triggers on hearing another, where the `ON` is written
  /// (docs/formats/events.md § "Triggers" - by).
  package var on: SourceLocation?
  /// The run it happens in: the `TRIGGER`'s, or, for one an `ON` makes, the run of what
  /// the `ON` heard (docs/formats/events.md § "Triggers" - run).
  package var run: Int?

  var json: JSONValue {
    var at = at.json.objectValue ?? [:]
    at["via"] = .array(via.map(JSONValue.string))
    return [
      "data": data, "after-step": afterStepRun.map { .number(Double($0)) } ?? .null,
      "at": .object(at),
    ]
  }
}

/// A watcher as planned: a watchable and its arguments, each a tagged value
/// (`{"value": …}`, or `{"read": "param.installer.output"}`, worked out where it's armed)
/// (docs/wrapp/states-and-signals.md § "Signals").
package struct PlannedWatcher: Sendable, Hashable {
  package enum Kind: Sendable, Hashable {
    /// `LOG <path> MATCHES <regex>` or `CONTAINS <text>`.
    case log(path: JSONValue, pattern: String, isRegex: Bool)
    case file(path: JSONValue)
    case grows(path: JSONValue)
    case stalled(path: JSONValue, seconds: Double)
    /// `QUIET <signal>… --for=<duration>`: the signals' declarations.
    case quiet(signals: [String], seconds: Double)
    case process(ProcessTarget, event: ProcessEvent)
    /// `OUTPUT MATCHES <regex>` or `CONTAINS <text>`, in a `WITH`: what its statement's
    /// process writes (docs/wrapp/states-and-signals.md § "Events of a statement's own").
    case output(OutputOf, pattern: String, isRegex: Bool)
    /// `EXIT` and `WINDOW`, in a `WITH`: its statement's process ending, and showing one.
    case exit, window
    /// A registered watchable's: its handler asked to `watch`.
    case registered(RegisteredWatcher)
    /// An event the work of the code instruction whose use's `WITH` it's in triggers, and
    /// its data's schema (docs/extensions/protocol/needs.md
    /// § "`trigger`: an instruction's event").
    case event(name: String, schema: JSONValue)
  }

  /// Which process a `PROCESS` watches.
  package enum ProcessTarget: Sendable, Hashable {
    /// A process handle: `{"read": "param.installer"}` or `{"read": "process.server"}`.
    case handle(String)
    /// `--named=<name>`: any process on the Mac with exactly that name.
    case named(String)
  }

  /// Which of its process's output an `OUTPUT` watches: all of it, or one of its streams.
  /// Each is the name of the file it's kept in.
  package enum OutputOf: String, Sendable, Hashable {
    case output, stdout, stderr
  }

  package enum ProcessEvent: String, Sendable, Hashable {
    case start, end, window
  }

  package var kind: Kind
  package var at: SourceLocation

  /// Whether it reads the stage's tree: a path in the app.
  var readsTree: Bool {
    switch kind {
    case .log(let path, _, _), .file(let path), .grows(let path), .stalled(let path, _):
      guard let text = path["value"]?.stringValue else { return false }
      return !text.hasPrefix("/")
    case .quiet, .process, .output, .exit, .window, .registered, .event: return false
    }
  }
}

/// Something the builder does where the run order reaches it, before the step it's
/// attached to: a trigger that follows the run order, reported there, or a watcher armed.
package enum PlannedPoint: Sendable, Hashable {
  case trigger(PlannedTrigger)
  case arm(PlannedArming)
  /// A statement worked out while planning, reported where the run order reaches it
  /// (docs/formats/events.md § "The builder's events").
  case statement(PlannedStatement)

  /// The statement it is, if it's one.
  package var statement: PlannedStatement? {
    if case .statement(let statement) = self { statement } else { nil }
  }
}

/// A watcher armed where the run order reaches it: a signal with no parameters, armed by
/// its declaration, or an `ON`'s watcher written in place, armed from its line
/// (docs/wrapp/states-and-signals.md § "Arming a signal").
package struct PlannedArming: Sendable, Hashable {
  /// The signal's declaration, or the `ON`'s, for one written in place.
  package var key: String
  /// Its name, reported with its triggers; nil for an `ON`'s watcher written in place.
  package var name: String?
  package var watcher: PlannedWatcher
  /// Whether it's the top level's, armed for the whole build; otherwise it's disarmed at
  /// the end of the stage it's armed in.
  package var wholeBuild: Bool
  /// The stage whose tree it's armed in, as the plan names it; nil for a top level's.
  package var stage: String?
}

/// A signal a step arms or waits for, by its option: `--monitor-process`,
/// `--ready-when`, `--fail-when` or `--done-when`
/// (docs/wrapp/states-and-signals.md § "Arming a signal").
package struct StepSignal: Sendable, Hashable {
  package enum Role: String, Sendable, Hashable {
    case monitor = "monitor-process"
    case ready = "ready-when"
    case fail = "fail-when"
    case done = "done-when"
  }

  package var role: Role
  package var key: String
  package var name: String
  /// Its watcher, its parameter of kind `process` read as `param.<name>`, for a signal
  /// with parameters, which the step arms; nil for one armed already.
  package var watcher: PlannedWatcher?
  /// The parameter given the process.
  package var processParam: String?
  /// The signal's `PARAM`s, worked out while planning, each with what it was given, which
  /// are reported just before the step arming it starts, when it runs
  /// (docs/formats/events.md § "The builder's events").
  package var params: [PlannedStatement] = []
}

/// An `ON` that hears moments as the build runs: what it listens to, the steps it listens
/// through, and its body, as tagged values (docs/wrapp/states-and-signals.md
/// § "Where `ON` can be written").
package struct PlannedListener: Sendable, Hashable {
  /// The signal it listens to: a named signal's declaration, or its own, for a watcher
  /// written in place.
  package var key: String
  /// It hears what happens while the steps numbered after `from`, up to `to`, run.
  package var from: Int
  package var to: Int
  /// `--when`'s condition, tagged.
  package var when: JSONValue?
  package var latest: Bool
  package var body: [ListenerNode]
  /// The states its body reads, at each step it listens through, by the name it reads
  /// them as: states are known when planned (docs/wrapp/states-and-signals.md
  /// § "Known when planning").
  package var states: [Int: [String: JSONValue]] = [:]
  package var at: SourceLocation
  /// For one in a `WITH`, the number of the step it's of: it listens while that step's
  /// process is alive, whatever step is running
  /// (docs/wrapp/syntax.md § "`WITH`: what's attached to a statement").
  package var step: Int?
  /// For one in a `WITH`, its watcher, armed with the step's process; nil for an
  /// `ON SIGNAL`, whose signal is armed already.
  package var watcher: PlannedWatcher?
}

/// What the `WITH` of a `RUN` or `START` in a build asks of its process, but its mounts,
/// which are among the step's options
/// (docs/wrapp/syntax.md § "`WITH`: what's attached to a statement").
package struct PlannedWith: Sendable, Hashable {
  /// Whether it holds an `ON`, so the statement's process is watched.
  package var hears = false
  /// Whether an `ON` holds a `READY`, which the `START` waits for.
  package var waitsForReady = false
  /// Each `ON` holding one of the statement's own commands, as the step's key holds it: one
  /// that only reports changes nothing the step makes
  /// (docs/building/what-builds-keep.md § "Layers").
  package var keyed: [JSONValue] = []
}

/// A command an `ON` in a `WITH` gives its own statement.
package enum OwnCommand: Sendable, Hashable {
  /// `STOP`: its process is ended, and the statement succeeds.
  case stop
  /// `FAIL`: its process is ended, and the statement fails, for this reason, tagged.
  case fail(JSONValue?)
  /// `READY`: what follows the `START` goes on.
  case ready
}

/// A node of a build's `ON` body: a `TRIGGER`, in a `WITH` a command of its statement's,
/// or an `IF` around them.
package indirect enum ListenerNode: Sendable, Hashable {
  /// A `TRIGGER`: its signal, and each field's value, tagged, defaults filled in.
  case trigger(key: String, signal: String, fields: [String: JSONValue], at: SourceLocation)
  /// An `IF`'s branches: each condition tagged, nil for an `ELSE`; and its statement,
  /// reported with the branch taken.
  case branches([ListenerBranch], decision: IfDecision)
  case command(OwnCommand, at: SourceLocation)
  /// A statement, reported as it runs.
  /// docs/formats/events.md § "The builder's events"
  case statement(PlannedStatement)
}

package struct ListenerBranch: Sendable, Hashable {
  package var condition: JSONValue?
  package var body: [ListenerNode]
  /// Its place among the `IF`'s branches as written, from 0.
  package var index = 0
}

/// A build's `ON` body's `IF` as the bus decides it: its statement, its branches as
/// written, and whether the last is an `ELSE`.
package struct IfDecision: Sendable, Hashable {
  package var statement: PlannedStatement
  package var branches: Int
  package var lastIsElse: Bool
}

/// Where an end step is: the stage whose `ON BUILD END` registered it, and which body it's
/// in, counted in the order they run (docs/wrapp/instructions/on.md § "`ON BUILD END`").
package struct EndPlace: Sendable, Hashable {
  package var stage: String?
  package var body: Int
}
