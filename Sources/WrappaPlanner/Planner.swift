import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What planning is given: the Wrappfile, what the caller allows and gives, and the Mac
/// it's planned for (docs/execution-model.md § "The phases" - planning may read the
/// inputs and the Mac's facts).
package struct PlanningRequest: Sendable {
  /// The Wrappfile, absolute.
  package var wrappfile: URL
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
  /// wrappa's own revision.
  package var wrappaRevision: String
  /// The inputs' values, by name (docs/wrappfile/input.md § "Giving one").
  package var inputs: [String: GivenInput]
  /// The folder a relative path given as an input is in: the current directory, as on the
  /// command line (docs/wrappfile/input.md § "Its value").
  package var currentDirectory: String

  package init(
    wrappfile: URL, target: String? = nil, access: Access = Access(), appID: String? = nil,
    icon: String? = nil, mac: Mac, launcherRevision: String, wrappaRevision: String,
    inputs: [String: GivenInput] = [:],
    currentDirectory: String = FileManager.default.currentDirectoryPath
  ) {
    self.inputs = inputs
    self.currentDirectory = currentDirectory
    self.wrappfile = wrappfile
    self.target = target
    self.access = access
    self.appID = appID
    self.icon = icon
    self.mac = mac
    self.launcherRevision = launcherRevision
    self.wrappaRevision = wrappaRevision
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

/// Works a Wrappfile out into a plan (docs/building/planning.md).
package enum Planner {
  package static func plan(_ request: PlanningRequest) async throws(PlanningFailed) -> Plan {
    let text: String
    do {
      text = try String(contentsOf: request.wrappfile, encoding: .utf8)
    } catch {
      throw PlanningFailed(problems: [
        Problem(
          check: "file-missing",
          message:
            "can't read \(request.wrappfile.path(percentEncoded: false)): \(error.localizedDescription)",
          location: nil)
      ])
    }
    var planning = Planning(request: request)
    return try await planning.plan(text: text)
  }
}

/// One planning run's state.
struct Planning {
  let request: PlanningRequest
  let signatures = Signatures()
  var problems: [Problem] = []
  /// The steps of the stage, or top level, being planned.
  var steps: [PlannedStep] = []
  /// What the stage, or top level, being planned records.
  var app = AppRecord()
  var launch: PlannedLaunch?
  /// Whether what's being planned has a tree: the steps are skipped where it hasn't
  /// (docs/execution-model.md § "The top level and the tree").
  var hasTree = true
  /// The stage being planned; nil for a file's top level.
  var stage: StageKey?
  /// What reads as written but may not be what was meant.
  var warnings: [Problem] = []
  /// The values declared so far along the run order.
  let scope: Scope
  /// Every expression in the files, parsed once; nil for one that doesn't parse.
  var expressions: [ExpressionKey: ValueExpression?] = [:]
  /// What the built Wrappfile declares and reads.
  var file = FileValues()
  /// What the build may reach: what the caller allows, and the paths and URLs its inputs
  /// name (docs/wrappfile/input.md § "What it allows").
  var access: Access
  /// The Wrappfile built and its modules.
  var program: Program
  var graph = StageGraph()
  var checked = ScopeCheck()
  /// The stages planned, each once, and what they have at their ends.
  var stageResults: [StageKey: StageResult] = [:]
  var running: Set<StageKey> = []
  /// The stages planned, in the order they finish: one another needs first
  /// (docs/building/planning.md § "Its schema" - `stages`).
  var planned: [PlannedStage] = []
  /// The built Wrappfile's top level as it stands where the stage being planned runs.
  var topNames: NameTable = [:]
  /// What its top level recorded, which, with a target, every stage starts from.
  var topRecords: (AppRecord, PlannedLaunch?) = (AppRecord(), nil)
  var rootParamValues: [String: Evaluated]?
  /// Each module's one instance, by its file.
  var instances: [Int: ModuleInstance] = [:]
  /// Custom instructions, expansions and launch blocks.
  var flow = FlowState()
  /// Whether a `REGISTER EDITOR` has been reached, whose options an `EDIT` may take.
  var editorRegistered = false
  /// Where planning is in custom instructions' bodies.
  var expansion = Expansion() {
    didSet { scope.readPrefix = expansion.readPrefix }
  }

  init(request: PlanningRequest, lint: Bool = false) {
    self.request = request
    access = request.access
    scope = Scope(mac: request.mac, lint: lint)
    program = Program(access: request.access, root: request.wrappfile.deletingLastPathComponent())
  }

  /// The Wrappfile's path as `at.file` gives it: from the folder of the Wrappfile the
  /// build was given (docs/building/planning.md § "Its schema").
  var fileName: String { request.wrappfile.lastPathComponent }
  /// The folder a relative path is in: that of the file whose line is being planned
  /// (docs/wrappfile/paths.md § "Paths without a scheme").
  var folder: URL {
    program.files.indices.contains(scope.file)
      ? program.files[scope.file].folder : request.wrappfile.deletingLastPathComponent()
  }

  mutating func plan(text: String) async throws(PlanningFailed) -> Plan {
    prepare(Program.load(request.wrappfile, text: text, access: request.access))
    return try await plan()
  }

  /// Reads what's planned: every file's problems from parsing, binding and reading it,
  /// every expression parsed, the stages found, and every name's scope checked, every
  /// stage and branch (docs/cli.md § "What it checks").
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
  }

  /// Plans what's been read: the target and what it needs, in the run order; what was
  /// found wrong fails it, as it fails `lint` (docs/cli.md § "Check ids" - planning
  /// reports problems with the same ids).
  mutating func plan() async throws(PlanningFailed) -> Plan {
    var target: StageKey?
    if let name = request.target {
      target = graph.target(name)
      if target == nil {
        problems.append(
          Problem(
            check: "unknown-target",
            message: "--target \(name) names no stage: "
              + (graph.order.isEmpty
                ? "the Wrappfile has none"
                : "there are "
                  + graph.order.map { graph.stages[$0]!.display }.joined(separator: ", ")),
            location: nil))
      }
    } else if !Self.hasSteps(program.files[0].bound.nodes) {
      // docs/wrappfile/blocks-and-scope.md § "The top level" - a file with no top-level
      // steps can't be built without a target.
      problems.append(
        Problem(
          check: "nothing-to-build",
          message: "the top level has no steps to build: give a --target, one of its stages",
          location: nil))
    }
    var stages: [PlannedStage] = []
    if let target {
      // docs/execution-model.md § "With a target" - the top level runs first, without a tree.
      await planTopLevel(hasTree: false)
      topNames = scope.names
      topRecords = (app, launch)
      if let result = await planStage(target) {
        app = result.app
        launch = result.launch
        await planLaunchBlock(endNames: result.names)
      }
      stages = planned
    } else if !problems.contains(where: { $0.check == "nothing-to-build" }) {
      // docs/execution-model.md § "Without one" - the top level is one stage, from an
      // empty tree, its stages planned where it needs them.
      await planTopLevel(hasTree: true)
      await planLaunchBlock(endNames: scope.names)
      stages = planned + [PlannedStage(name: nil, from: nil, steps: steps)]
    }
    readWarnings()
    problems = Self.once(problems)
    // docs/cli.md § "What it checks" - without the inputs a target reads, it's checked
    // but not planned.
    if launch == nil && problems.isEmpty && !scope.readsUngiven {
      problems.append(
        Problem(
          check: "no-launch",
          message: "nothing says what the app runs: give it a LAUNCH",
          location: nil))
    }
    if !problems.isEmpty {
      throw PlanningFailed(problems: problems, warnings: Self.once(warnings))
    }
    warnings += Self.accessWarnings(request.access)
    return Plan(
      target: target.map { graph.stages[$0]!.display },
      app: PlannedApp(
        id: request.appID ?? app.defaultID, name: app.name, icon: request.icon ?? app.icon,
        launcherRevision: request.launcherRevision,
        entitlements: Array(Set(app.entitlements)).sorted()),
      inputs: scope.inputsRead, stages: stages,
      launch: launch, warnings: Self.once(warnings), wrappa: request.wrappaRevision,
      inputAccess: Access(
        paths: access.paths.filter { !request.access.paths.contains($0) },
        requests: access.requests.filter { !request.access.requests.contains($0) }))
  }

  mutating func planInstruction(_ instruction: any WrappaInstruction.Type, _ bound: BoundNode)
    async
  {
    let node = bound.syntax
    let signature = instruction.signature
    // docs/wrappfile/paths.md § "`stage://`" - a stage it adds from is planned first, the
    // step waiting for it.
    if signature.keyword == "ADD", let source = bound.arguments.first,
      case .literal(.string(let path)) = source.value, StagePath.split(path) != nil
    {
      guard await stageSource(path, at: source.location) != nil else { return }
    }
    guard var planned = use(of: bound) else { return }
    if signature.keyword == "ADD", case .string(let path)? = planned.use.arguments.first,
      StagePath.split(path) != nil
    {
      guard let written = await stageSource(path, at: planned.arguments[0]) else { return }
      planned.use.arguments[0] = .string(written)
    }
    let (use, optionLocations, argumentLocations) = (
      planned.use, planned.options, planned.arguments
    )
    let foreign = planned.foreign
    let made: any WrappaInstruction
    do {
      made = try instruction.make(use)
    } catch {
      for problem in error.problems {
        let location =
          problem.option.map { optionLocations[$0] } ?? problem.argument.flatMap {
            $0 < argumentLocations.count ? argumentLocations[$0] : nil
          } ?? node.location
        problems.append(Problem(check: problem.check, message: problem.message, location: location))
      }
      return
    }
    let context = PlanStepContext(
      request: request, access: access, folder: folder, at: node.location)
    do {
      try await made.body(context)
    } catch let problem as Problem {
      problems.append(problem)
      return
    } catch {
      problems.append(
        Problem(
          check: "refused", message: "\(signature.keyword): \(error)", location: node.location))
      return
    }
    // docs/wrappfile/instructions.md § "EDIT" - an option no editor in the stage takes is
    // an error. wrappa's own editors are declared on EDIT; a registered one's are planned
    // from M5, so with none registered, an option EDIT doesn't declare is no editor's.
    if signature.keyword == "EDIT" && !editorRegistered && !foreign.isEmpty {
      for option in foreign {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "EDIT --\(option.name): no editor in the stage takes it",
            location: option.location))
      }
      return
    }
    // docs/wrappfile/instructions.md § "RUN" - an option RUN doesn't have is its command
    // runner's; EDIT's are its editors'. Neither is planned until M3.
    if let option = foreign.first {
      problems.append(
        Problem(
          check: "not-yet-supported",
          message:
            "\(signature.keyword) --\(option.name): a command runner's, editor's or signal's "
            + "options are planned from M3",
          location: option.location))
      return
    }
    if let record = await context.app {
      merge(record)
      return
    }
    var step = PlannedStep(
      keyword: signature.keyword,
      options: use.options.map { .init(name: $0.name, value: $0.value) },
      arguments: use.arguments, at: node.location, via: expansion.via)
    if signature.keyword == "ADD" {
      // docs/building/planning.md § "Its schema" - which unpacker unpacks: wrappa's own,
      // as no other can be registered yet (M5); and a download no checksum pins has its
      // key worked out when built, from what it got.
      if use.options.contains(where: { $0.name == "unpack" }) { step.unpacker = "wrappa" }
      step.keyWorkedOutWhenBuilt = await context.unpinnedDownload
    }
    steps.append(step)
  }

  /// Each value an `APP` gives replaces the last, but `--entitlement`, which adds up
  /// (docs/wrappfile/instructions.md § "APP").
  mutating func merge(_ record: AppRecord) {
    app.defaultID = record.defaultID ?? app.defaultID
    app.name = record.name ?? app.name
    if let icon = record.icon {
      app.icon = icon
      app.iconChecksum = record.iconChecksum
    }
    app.entitlements += record.entitlements
  }
}

extension Problem {
  /// A problem the parser found.
  init(_ problem: SyntaxProblem) {
    self.init(check: problem.check, message: problem.message, location: problem.location)
  }
}
