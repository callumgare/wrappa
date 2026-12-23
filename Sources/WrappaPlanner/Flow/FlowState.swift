import WrappaExtensionKit
import WrappaSyntax

/// A custom instruction a `.wap` file registers with a block, as planning found it where it's
/// defined: its body, and what the body reads, the names and params there
/// (docs/wrapp/blocks-and-scope.md § "In a `REGISTER` block").
struct Definition {
  /// Its name, upper case.
  var name: String
  var node: BoundStatement
  /// The file it's written in.
  var file: Int
  /// The names where it's defined, its own included.
  var names: NameTable
  /// The params the blocks around it have: an outer block's, a module's.
  var params: [String: Evaluated]
  /// A code instruction's registration; nil for a block's.
  var code: CodeRegistration?
  /// Whether it's registered at the built `.wap` file's own top level, where what `FROM`
  /// passes on is restricted in its body (docs/wrapp/instructions/from.md § "FROM").
  var topLevel = false
}

/// Where planning is in custom instructions' bodies: each expansion is planned as if its
/// body were written where it's used (docs/wrapp/instructions/register.md § "REGISTER INSTRUCTION").
struct Expansion {
  /// The expansion whose declarations are being made: 0 outside every body.
  var id = 0
  /// The instructions the node being planned was expanded from, outermost first
  /// (docs/building/planning.md § "A launch's nodes" - `via`).
  var via: [String] = []
  /// The names where each use being expanded is, outermost first.
  var useSites: [NameTable] = []
  /// Where each use being expanded is, outermost first.
  var uses: [SourceLocation] = []
  /// The definitions being expanded, so none is expanded inside itself.
  var expanding: [DeclID] = []
  /// Those of them that are code instructions, whose steps are known only once their
  /// handlers answer, so a cycle through one is found while planning.
  var code: Set<DeclID> = []
  /// What a name read in the body is written in front of in the launch: the module names
  /// the bodies being expanded are reached through, as the launch names their things.
  var readPrefix = ""
  /// The handles the body names by names of its own: its `PARAM`s of a handle's kind, and
  /// the handle it returns, by the name the body gives each
  /// (docs/wrapp/blocks-and-scope.md § "Lexical scope").
  var handles: [String: HandleAlias] = [:]
  /// The keys of the names the body's handle params were given in its names, which are
  /// the body's own, never declared where it's used.
  var aliasKeys: Set<String> = []
}

/// What a name a body gives a handle stands for where the body is used: a `PARAM` of a
/// handle's kind, given a handle by its name, or the handle the body returns, named by the
/// use's `AS`.
struct HandleAlias: Equatable {
  /// Its kind; nil for what a use another instruction returns gives, known once it's planned.
  var kind: Schema.HandleKind?
  /// The name the plan knows it by: a process's or mount's (nil for an unnamed one), or a
  /// state's as a launch reads it (`state.mode`, `tools::state.mode`).
  var name: String?
  /// Its declaration, for a state, signal, store, lock or stage.
  var entry: NameEntry?
  /// Whether it's a `PARAM`, read as `${param.<name>…}`, rather than a returned handle.
  var isParam: Bool
}

/// A `LAUNCH` block reached by the build, planned once the target is, from the build's end
/// (docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block").
struct PendingLaunch {
  var node: BoundStatement
  var file: Int
  var params: [String: Evaluated]
  /// The names at its line, for what a body it's in reads where it's defined.
  var names: NameTable
  var expansion: Expansion
  /// Whether it's written at the built `.wap` file's own top level, or in a body that's
  /// restricted as one (a top-level `REGISTER` block's), where it takes effect with a
  /// target too (docs/wrapp/instructions/from.md § "FROM").
  var topLevel = false
}

/// What `IF`s, loops, custom instructions and launch blocks add to a planning run.
struct FlowState {
  /// Each custom instruction registered with a block, by its declaration.
  var definitions: [DeclID: Definition] = [:]
  /// How many expansions have been made, for the next one's id.
  var expansions = 0
  var pendingLaunches: [PendingLaunch] = []
  /// Whether a launch's nodes are being planned.
  var inLaunch = false
  /// How deep in expansions the launch being planned starts: deeper, a node is reached
  /// through a custom instruction it uses.
  var launchDepth = 0
  /// How deep in a launch's blocks planning is: a launch's own `CONST` at its top is known
  /// when planned, one in a block when reached.
  var launchBlocks = 0
  /// For each `LAYER-HINT` being planned, how deep in expansions it is: deeper, another is
  /// one inside it, through a custom instruction.
  var layerHints: [Int] = []
  /// For each loop being planned, how deep in expansions it is: deeper, a declaration is
  /// one in its body, through a custom instruction.
  var loops: [(depth: Int, keyword: String)] = []
  /// How many nodes have been planned, to stop an expansion that grows without end.
  var planned = 0
  /// Whether planning stopped there.
  var tooMany = false
  /// The names a launch's `START`s give their processes, for a `PROCESS` watcher there.
  var launchStarted: Set<String> = []
  /// The registered watchable's program an `ON` in a launch listens with, as it's planned.
  var launchListenHandler: PlannedHandler?
  /// The signals the launch being planned declares itself.
  var launchSignalKeys: Set<String> = []
  /// The signals declared outside the launch that it names, in the order first named
  /// (docs/building/planning.md § "Its schema" - a block's `signals`).
  var launchOutside: [String] = []
  /// A launch's `ON SIGNAL`s of a name a code instruction's use below may declare, held
  /// until it does, each where it was written (`HeldLaunchOn.id`, a placeholder's), and
  /// each planned once its signal is declared, by its placeholder's id.
  var heldLaunchOns: [HeldLaunchOn] = []
  var plannedLaunchOns: [Int: PlannedStatement] = [:]
  /// Each `REGISTER UNPACKER` and `REGISTER PATH-SCHEME` reached, by the order it was
  /// reached in, and how many have been, newest first.
  /// docs/extensions/extension-points.md § "Which one is used"
  var registrations: [Int: Registration] = [:]
  var registrationCount = 0
  /// The downloads registered schemes do for the use being planned, for its step's
  /// `handled-by`.
  var handlings: [PlannedHandling] = []
  /// The SHA-256 of each path scheme's program asked to resolve a path the use reads, and
  /// of each command runner's program asked about its command.
  var resolvedBy: [String] = []
  /// The same, for the paths among a value's (a code instruction's), which aren't the
  /// step's sources: collected for its execute steps' keys.
  var valueResolvedBy: [String] = []
  /// While a block command runner's steps are planned: the `RUN`'s `--uses` and
  /// `--network` added to each `RUN` and `START` among them, and the runners whose blocks
  /// are being planned, by their registrations' order, so one reached again is a cycle
  /// (docs/extensions/extension-points.md § "Its forms").
  var runOptionsAdded: [InstructionUse.GivenOption] = []
  var runnersPlanning: [Int] = []
  /// The runners that rewrote the command of the `RUN` or `START` being planned, in order
  /// (docs/building/planning.md § "Handlers a step uses" - `rewritten-by`).
  var rewrittenBy: [String] = []
}

/// An `ON SIGNAL` in a launch held for a code instruction's use to declare its signal: its
/// node, the names it could read where it was written, and its placeholder's id.
struct HeldLaunchOn {
  var node: BoundStatement
  var keyword: Keyword
  var name: String
  var names: NameTable
  var id: Int
}
