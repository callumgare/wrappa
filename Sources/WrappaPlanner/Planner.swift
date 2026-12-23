import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What planning is given: the `.wap` file, what the caller allows and gives, and the Mac
/// it's planned for (docs/execution-model.md § "The phases" - planning may read the
/// inputs and the Mac's facts).
package struct PlanningRequest: Sendable {
  /// The `.wap` file, absolute.
  package var file: URL
  /// The file's text in place of what's on disk, as a code editor has it
  /// (docs/swift-api.md § "Describing a build").
  package var text: String?
  package var target: String?
  package var access: Access
  /// The caller's app id, which wins over `APP --default-id`.
  package var appID: String?
  /// The caller's icon, an absolute path, which wins over `APP --icon`.
  package var icon: String?
  /// The Mac it's planned for.
  package var mac: Mac
  /// The launcher's revision, recorded as the app's executable.
  package var launcherRevision: String
  /// The version of wrappa that plans it, which the plan records as its `wrappa`.
  package var wrappaVersion: String
  /// The inputs' values, by name (docs/wrapp/instructions/input.md § "Giving one").
  package var inputs: [String: GivenInput]
  /// The folder a relative path given as an input is in: the current directory, as on the
  /// command line (docs/wrapp/instructions/input.md § "Its value").
  package var currentDirectory: String
  /// The search path a step's programs are looked up on, and its `PATH` worked out from
  /// (docs/isolation.md § "The search path").
  package var searchPath: [String]
  /// What executable handlers are asked through: their signatures, their uses' steps
  /// (docs/extensions/executable-handlers.md § "When it's asked"). Nil asks none: each
  /// code instruction's uses are unchecked.
  package var handlers: (any HandlerAsking)?
  /// Where a pinned handler is copied, and run from
  /// (docs/extensions/executable-handlers.md § "Registering one").
  package var handlerCopies: HandlerCopies?
  /// The first bytes of a download already in the download cache, by its checksum, so an
  /// unpacker that matches by them is chosen while planning
  /// (docs/extensions/extension-points.md § "Which one is used"); nil when it isn't there.
  package var cachedFirstBytes: (@Sendable (String) -> [UInt8]?)?
  /// The core modules the program using wrappa includes, by name: what `USE <name>` reads
  /// (docs/modules/overview.md § "Core modules").
  package var coreModules: [String: CoreModuleText] = [:]

  /// The core modules' handlers, which their `.wap` files' `REGISTER`s name.
  package var coreHandlers: [CoreHandlerSet] { coreModules.values.map(\.handlers) }

  package init(
    file: URL, target: String? = nil, access: Access = Access(), appID: String? = nil,
    icon: String? = nil, mac: Mac, launcherRevision: String, wrappaVersion: String,
    inputs: [String: GivenInput] = [:],
    currentDirectory: String = FileManager.default.currentDirectoryPath,
    searchPath: [String] = ProgramResolver.macOSFolders
  ) {
    self.searchPath = searchPath
    self.inputs = inputs
    self.currentDirectory = currentDirectory
    self.file = file
    self.target = target
    self.access = access
    self.appID = appID
    self.icon = icon
    self.mac = mac
    self.launcherRevision = launcherRevision
    self.wrappaVersion = wrappaVersion
  }
}

/// The facts about a Mac a plan reads (`${platform.…}`), given rather than read, so a plan
/// is the same wherever it's made from the same facts.
public struct Mac: Sendable, Hashable {
  public var arch: String
  public var macos: String
  public var home: String

  public init(arch: String, macos: String, home: String) {
    self.arch = arch
    self.macos = macos
    self.home = home
  }
}

/// A plan that couldn't be made: every problem found, and the warnings found with them.
public struct PlanningFailed: Error, Sendable {
  public var problems: [Problem]
  public var warnings: [Problem] = []
}

extension PlanningRequest {
  /// The `.wap` file's text: `text` when it's given, else what's on disk. A folder is refused, as a command that builds or checks one
  /// file takes a file (docs/check-ids.md § "`not-a-file`").
  func readFile() -> Result<String, Problem> {
    let path = file.path(percentEncoded: false)
    var isFolder: ObjCBool = false
    if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
      return .failure(
        Problem(
          check: "not-a-file", message: "\(path) is a folder: give the path of a .wap file",
          location: nil))
    }
    if let text { return .success(text) }
    do {
      return .success(try String(contentsOf: file, encoding: .utf8))
    } catch {
      return .failure(
        Problem(
          check: "file-missing", message: "can't read \(path): \(error.localizedDescription)",
          location: nil))
    }
  }
}

/// Works a `.wap` file out into a plan (docs/building/planning.md).
package enum Planner {
  package static func plan(_ request: PlanningRequest) async throws(PlanningFailed) -> Plan {
    let text: String
    switch request.readFile() {
    case .success(let read): text = read
    case .failure(let problem): throw PlanningFailed(problems: [problem])
    }
    var planning = Planning(request: request)
    return try await planning.plan(text: text)
  }
}

/// One planning run's state.
struct Planning {
  let request: PlanningRequest
  let signatures = Signatures()
  /// The programs its steps use, looked up once each for the whole plan.
  let lookups = ProgramLookups()
  var problems: [Problem] = []
  /// The steps of the stage, or top level, being planned.
  var steps: [PlannedStatement] = []
  /// What the stage, or top level, being planned records.
  var app = AppRecord()
  var launch: PlannedLaunch?
  /// Whether what's being planned has a tree: the steps are skipped where it hasn't
  /// (docs/execution-model.md § "The top level and the tree").
  var hasTree = true
  /// The stage being planned; nil for a file's top level.
  var stage: StageKey?
  /// With a target, the top level's statements
  /// (docs/execution-model.md § "The top level and the tree").
  var topLevel: [PlannedPoint]?
  /// What reads as written but may not be what was meant.
  var warnings: [Problem] = []
  /// What lint couldn't check: a code instruction's use its handler couldn't check, a
  /// read of a signal only a use lint couldn't plan may declare.
  var unchecked: [UncheckedUse] = []
  /// The values declared so far along the run order.
  let scope: Scope
  /// Every expression in the files, parsed once; nil for one that doesn't parse.
  var expressions: [ExpressionKey: ValueExpression?] = [:]
  /// What the built `.wap` file declares and reads.
  var file = FileValues()
  /// What the build may reach: what the caller allows, and the paths and URLs its inputs
  /// name (docs/wrapp/instructions/input.md § "What it allows").
  var access: Access
  /// The `.wap` file built and its modules.
  var program: Program
  var graph = StageGraph()
  var checked = ScopeCheck()
  /// The stages planned, each once, and what they have at their ends.
  var stageResults: [StageKey: StageResult] = [:]
  var running: Set<StageKey> = []
  /// The stages planned, in the order they finish: one another needs first
  /// (docs/formats/plan.md § "The run order" - a stage it's built FROM is run before it).
  var planned: [PlannedStage] = []
  /// The built `.wap` file's top level as it stands where the stage being planned runs.
  var topNames: NameTable = [:]
  /// What its top level recorded, which, with a target, every stage starts from.
  var topRecords: (AppRecord, PlannedLaunch?) = (AppRecord(), nil)
  /// The top level's own `FROM`, as the plan writes it; and the names it passed on, which
  /// reach the top level alone (docs/wrapp/instructions/from.md § "FROM").
  var topFrom = TopFrom()
  var rootParamValues: [String: Evaluated]?
  /// Each module's one instance, by its file.
  var instances: [Int: ModuleInstance] = [:]
  /// Custom instructions, expansions and launch blocks.
  var flow = FlowState()
  /// What's alive along the stage being planned.
  var processes = AliveState()
  /// The stores and locks declared, and the stores the build and the launch use.
  var stores = StorePlanning()
  /// Signals, `ON`s and triggers along the run order.
  var signals = SignalPlanning()
  /// The end steps planned.
  var buildEnd: [PlannedStatement] = []
  /// The watchers armed in the stage being planned, which a stage built `FROM` it arms again.
  var armings: [PlannedArming] = []
  /// The `ON BUILD END` blocks the stage being planned has reached, its parent's included.
  var endBlocks: [EndBlock] = []
  /// The statements numbered, and the runs planning reaches.
  var recorder = RunRecorder()
  /// Where planning is in custom instructions' bodies.
  var expansion = Expansion() {
    didSet {
      scope.readPrefix = expansion.readPrefix
      scope.handles = expansion.handles
    }
  }

  init(request: PlanningRequest, lint: Bool = false) {
    self.request = request
    access = request.access
    scope = Scope(mac: request.mac, lint: lint)
    program = Program(access: request.access, root: request.file.deletingLastPathComponent())
  }

  /// The `.wap` file's path as `at.file` gives it: from the folder of the `.wap` file the
  /// build was given (docs/formats/plan.md § "Content and spans").
  var fileName: String { request.file.lastPathComponent }
  /// The folder a relative path is in: that of the file whose line is being planned
  /// (docs/wrapp/paths.md § "Paths without a scheme").
  var folder: URL {
    program.files.indices.contains(scope.file)
      ? program.files[scope.file].folder : request.file.deletingLastPathComponent()
  }

  /// A folder's path as a plan records it, with no `/` at its end.
  static func folderPath(_ folder: URL) -> String {
    var path = folder.path(percentEncoded: false)
    if path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    return path
  }

  mutating func plan(text: String) async throws(PlanningFailed) -> Plan {
    let program = await Program.load(request.file, text: text, request: request)
    prepare(program)
    return try await plan()
  }

  /// Reads what's planned: every file's problems from parsing, binding and reading it,
  /// every expression parsed, the stages found, and every name's scope checked, every
  /// stage and branch (docs/cli/lint.md § "What it checks").
  mutating func prepare(_ program: Program) {
    // On a deep stack, as the scope check walks blocks nested as deep as binding reads.
    let start = self
    self = DeepStack.run {
      var planning = start
      planning.prepareHere(program)
      return planning
    }
  }

  private mutating func prepareHere(_ program: Program) {
    self.program = program
    for file in program.files {
      problems += file.tree.problems.map(Problem.init) + file.bound.problems
      warnings += file.tree.warnings.map(Problem.init) + file.bound.warnings
    }
    problems += program.problems
    for (index, file) in program.files.enumerated() {
      scope.file = index
      readFile(file.tree.nodes, recording: index == 0)
    }
    scope.file = 0
    graph = StageGraph(program, problems: &problems, warnings: &warnings)
    for cycle in graph.cycles() {
      let names = cycle.map { graph.stages[$0]!.name }
      problems.append(
        Problem(
          check: "stage-cycle",
          message: "the stage \(names[0]) builds on or adds from itself"
            + (names.count > 1 ? ", through \((names + [names[0]]).joined(separator: " › "))" : ""),
          location: graph.stages[cycle[0]]!.node.syntax.location))
    }
    checkScopes()
    checkRecursion()
    scope.declaredLines = checked.declaredLines
    checkGivenInputs()
    if scope.lint { warnNeverEnded() }
  }

  /// Plans what's been read: the target and what it needs, in the run order; what was
  /// found wrong fails it, as it fails `lint` (docs/cli.md § "Check ids" - planning
  /// reports problems with the same ids).
  mutating func plan() async throws(PlanningFailed) -> Plan {
    let target = resolvedTarget()
    var stages: [PlannedStage] = []
    if let target {
      // docs/execution-model.md § "With a target" - the top level runs first, without a tree.
      await planTopLevel(hasTree: false)
      // docs/formats/plan.md § "The run order" - with a target, the top level's
      // statements that have an effect come first.
      topLevel = takePendingStatements()
      topNames = scope.names
      topRecords = (app, launch)
      signals.topEndBlocks = endBlocks
      if let result = await planStage(target) {
        app = result.app
        launch = result.launch
        buildEnd = await planBuildEnd(result.endBlocks)
        await planLaunchBlock(endNames: result.names)
      }
      stages = planned
    } else if !problems.contains(where: { $0.check == "nothing-to-build" }) {
      // docs/execution-model.md § "Without one" - the top level is one stage, from an
      // empty tree, its stages planned where it needs them.
      await planTopLevel(hasTree: true)
      // The top level's names at its end, as planning its build-end blocks may leave
      // another file's in scope.
      let endNames = scope.names
      await describeRemovalsAtEnd()
      warnAliveAtEnd()
      var top = PlannedStage(name: nil, from: topFrom.from, steps: steps)
      top.after = signals.pending
      signals.pending = []
      buildEnd = await planBuildEnd(endBlocks)
      await planLaunchBlock(endNames: endNames)
      stages = planned + [top]
    }
    endHeldSignals()
    readWarnings()
    checkReturnedStoreKeys()
    problems = Self.once(problems)
    // docs/cli/lint.md § "What it checks" - without the inputs a target reads, it's checked
    // but not planned.
    if launch == nil && app.executable == nil && problems.isEmpty && !scope.readsUngiven {
      problems.append(
        Problem(
          check: "no-launch",
          message: "nothing says what the app runs: give it a LAUNCH, or an APP --executable",
          location: nil))
    }
    // docs/wrapp/instructions/app.md § "APP" - a target with --executable has no LAUNCH.
    if let launch, let executable = app.executable {
      problems.append(
        Problem(
          check: "launch-and-executable",
          message: "the app's executable is \(executable) (APP --executable), so nothing would "
            + "run its LAUNCH: give one or the other", location: launch.at))
    }
    // docs/wrapp/instructions/app.md § "APP" - `wrappa` isn't an app's id, the caller's included.
    if let id = request.appID, id.lowercased() == "wrappa" {
      problems.append(
        Problem(
          check: "reserved-app-id",
          message: "the build's app id `\(id)` is refused: `wrappa` can't be an app's id, as it "
            + "would share the folders wrappa keeps stores shared by key in", location: nil))
    }
    recordStoresRead()
    if !problems.isEmpty {
      throw PlanningFailed(problems: problems, warnings: Self.once(warnings))
    }
    warnings += Self.accessWarnings(request.access)
    if let icon = request.icon { warnUnlessIcns(icon, at: nil) }
    var plan = Plan(
      target: target.map { graph.stages[$0]!.display },
      app: PlannedApp(
        id: request.appID ?? app.defaultID, name: app.name, icon: request.icon ?? app.icon,
        iconChecksum: request.icon == nil ? app.iconChecksum : nil,
        launcherRevision: request.launcherRevision,
        entitlements: Array(Set(app.entitlements)).sorted(), executable: app.executable),
      inputs: scope.inputsRead, stages: stages,
      launch: launch, warnings: Self.once(warnings), wrappa: request.wrappaVersion,
      inputAccess: Access(
        paths: access.paths.filter { !request.access.paths.contains($0) },
        requests: access.requests.filter { !request.access.requests.contains($0) }),
      stores: plannedStores, signals: plannedSignals, buildEnd: buildEnd,
      buildEndAfter: signals.pending, listeners: signals.listeners)
    plan.topLevel = topLevel
    addRuns(to: &plan)
    return plan
  }
}
