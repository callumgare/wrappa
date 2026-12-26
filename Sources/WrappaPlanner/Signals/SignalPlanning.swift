import WrappaExtensionKit
import WrappaSyntax

/// A `SIGNAL` declared: its parameters, its watcher as written, and its data's fields
/// (docs/wrapp/instructions/signal.md § "SIGNAL").
struct SignalDecl {
  var key: String
  var id: DeclID
  /// Its name as the plan and the builder's events name it.
  var name: String
  var params: [SignalParam]
  /// Its watcher as written; nil for `MANUAL TRIGGER`.
  var watcher: WatcherWords?
  var fields: [SignalField]
  /// Its watcher worked out at its line, for one with no parameters.
  var planned: PlannedWatcher?
  var schema: JSONValue
  var fieldKinds: [String: JSONValue]
  var fieldDefaults: [String: JSONValue]
  /// Where it's declared, to work its watcher out where it's armed.
  var context: SignalContext
  /// Its line, and its `ON` line's in a block, for a launch's `SIGNAL` node.
  var at: SourceLocation
  var onAt: SourceLocation?
  /// Whether a code instruction's use declared it, whose triggers are known only as the
  /// build runs (docs/wrapp/states-and-signals.md § "A code instruction's signals").
  var byCode = false
}

/// An `ON SIGNAL` naming a signal no declaration makes, in a build with code
/// instructions: held until a use declares it, or the plan is done
/// (docs/wrapp/states-and-signals.md § "A code instruction's signals").
struct HeldOn {
  var listener: ActiveListener
  var name: String
  var at: SourceLocation
  /// The steps started before its line.
  var counter: Int
}

struct SignalParam {
  var name: String
  var isProcess: Bool
  /// Its default, which an arming that gives only the process leaves it.
  var value: Evaluated?
  var at: SourceLocation?
  /// Its line as written, for the statement reported where a step arms the signal.
  var written: String = "PARAM"
}

struct SignalField {
  var name: String
  var schema: Schema
  var defaultValue: JSONValue?
  var at: SourceLocation?
}

/// The names and params where something is written, to plan it there later: a signal's
/// watcher where it's armed, an `ON`'s body where it's heard, an end step at the build's end.
struct SignalContext {
  var names: NameTable
  var params: [String: Evaluated]
  var file: Int
  var expansion: Expansion
}

/// An `ON` listening along the run order, from its line to its stage's end
/// (docs/wrapp/states-and-signals.md § "Where `ON` can be written").
struct ActiveListener {
  enum Hears {
    case signal(key: String, id: DeclID)
    case stateChange(DeclID)
    case condition(Expression, holds: Bool)
    /// A watcher written in place: it hears only moments, as the build runs.
    case inline
  }

  var hears: Hears
  var node: BoundStatement
  /// The stage it's written in; nil for a top level.
  var owner: StageKey?
  var context: SignalContext
  /// Its record among the plan's listeners, for one that hears moments.
  var runtime: Int?
  /// The states its body reads when it's heard as the build runs.
  var stateReads: [String: DeclID] = [:]
}

/// An `ON BUILD END` reached: its body, planned at the build's end
/// (docs/wrapp/instructions/on.md § "`ON BUILD END`").
struct EndBlock {
  var node: BoundStatement
  var context: SignalContext
  /// The stage it belongs to, as the plan names it; nil for a top level's.
  var stage: String?
  var id: DeclID
  /// Whether it's written at the built `.wap` file's own top level, or in a body restricted
  /// as one: its steps use nothing only `FROM` gives (docs/wrapp/instructions/from.md § "FROM").
  var topLevel = false
}

/// What's armed by a process a `START` started, for `armed-twice`.
struct ArmedBy {
  var cause: String
  var process: String?
}

/// What planning keeps of signals along the run order.
struct SignalPlanning {
  var decls: [String: SignalDecl] = [:]
  /// The signals planned, by their declarations, in the order first declared.
  var order: [String] = []
  var lasting: [String: [PlannedTrigger]] = [:]
  var active: [ActiveListener] = []
  var listeners: [PlannedListener] = []
  /// What the next step, or stage, is to be given: triggers and armings reached.
  var pending: [PlannedPoint] = []
  /// The steps started so far, in the run order: a trigger's `after-step`.
  var counter = 0
  var queue: [PlannedTrigger] = []
  /// The `ON`s whose bodies are running, innermost last, by where each is written.
  var hearing: [SourceLocation] = []
  var draining = false
  var fired = 0
  /// What the step being planned arms or waits for, for `recordStep`.
  var nextStepSignals: [StepSignal] = []
  /// The `ON`s of the `WITH` of the step being planned, for `countStep`.
  var nextStepListeners: [WithListener] = []
  /// The top level's end blocks and armings, which a target's stages start from.
  var topEndBlocks: [EndBlock] = []
  /// The signals code instructions' uses declared, by the name the build reads them by:
  /// their declarations and schemas.
  var byCode: [String: (key: String, schema: JSONValue)] = [:]
  /// The `ON SIGNAL`s held until a use declares their signal.
  var held: [HeldOn] = []
}

/// An `ON` in a `WITH`, planned before its step is counted: its place along the run order,
/// and its record, which is of that step.
struct WithListener {
  var active: ActiveListener
  var planned: PlannedListener
}

/// The most triggers that follow the run order a plan holds, and the most that come from
/// one trigger as a build runs: an `ON` triggering a signal it hears would make them
/// without end.
package let mostTriggers = 50_000

/// A `SIGNAL`'s parts as written: its `PARAM`s, its `FIELD`s, its watcher, and whether it's
/// `MANUAL TRIGGER`.
struct SignalParts {
  var params: [SignalParam] = []
  var fields: [SignalField] = []
  var watcher: WatcherWords?
  var manual = false
  /// Its `ON` line, in a block.
  var onAt: SourceLocation?
}
