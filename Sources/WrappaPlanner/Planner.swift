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
  var steps: [PlannedStep] = []
  var app = AppRecord()
  var launch: PlannedLaunch?
  /// What reads as written but may not be what was meant.
  var warnings: [Problem] = []
  /// The values declared so far along the run order.
  let scope: Scope
  /// Every expression in the file, parsed once; nil for one that doesn't parse.
  var expressions: [ExpressionKey: ValueExpression?] = [:]
  /// What the whole file declares and reads.
  var file = FileValues()
  /// What the build may reach: what the caller allows, and the paths and URLs its inputs
  /// name (docs/wrappfile/input.md § "What it allows").
  var access: Access

  init(request: PlanningRequest, lint: Bool = false) {
    self.request = request
    access = request.access
    scope = Scope(mac: request.mac, lint: lint)
  }

  /// The Wrappfile's path as `at.file` gives it: from the folder of the Wrappfile the
  /// build was given (docs/building/planning.md § "Its schema").
  var fileName: String { request.wrappfile.lastPathComponent }
  var folder: URL { request.wrappfile.deletingLastPathComponent() }

  mutating func plan(text: String) async throws(PlanningFailed) -> Plan {
    let tree = Parser.parse(text, file: fileName, signatures: signatures)
    return try await plan(tree: tree, bound: Binder.bind(tree))
  }

  /// Plans a parsed and bound Wrappfile; what parsing and binding found wrong fails it,
  /// as it fails `lint` (docs/cli.md § "Check ids" - planning reports problems with the
  /// same ids).
  mutating func plan(tree: SyntaxTree, bound: BoundTree) async throws(PlanningFailed) -> Plan {
    if let target = request.target {
      problems.append(
        Problem(
          check: "not-yet-supported", message: "--target \(target): stages come with M2c",
          location: nil))
    }
    problems += tree.problems.map(Problem.init) + bound.problems
    readFile(tree.nodes)
    checkGivenInputs()
    // The default build: the top level is one stage, from an empty tree
    // (docs/execution-model.md § "Without one"). A node binding found wrong is reported
    // once, by binding.
    for node in bound.nodes {
      if node.isWellFormed {
        await planNode(node)
      } else {
        declareFailed(node)
      }
    }
    readWarnings()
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
      throw PlanningFailed(problems: problems, warnings: warnings)
    }
    if request.access.allowsAnyPath {
      // docs/isolation.md § "Allowed paths" - `*` allows any path, with a warning.
      warnings.append(
        Problem(
          check: "any-path-allowed",
          message: "any path outside the app may be read: paths aren't being checked",
          location: nil))
    }
    return Plan(
      target: nil,
      app: PlannedApp(
        id: request.appID ?? app.defaultID, name: app.name, icon: request.icon ?? app.icon,
        launcherRevision: request.launcherRevision,
        entitlements: Array(Set(app.entitlements)).sorted()),
      inputs: scope.inputsRead, stages: [PlannedStage(name: nil, steps: steps)],
      launch: launch, warnings: warnings, wrappa: request.wrappaRevision,
      inputAccess: Access(
        paths: access.paths.filter { !request.access.paths.contains($0) },
        requests: access.requests.filter { !request.access.requests.contains($0) }))
  }

  /// Plans one top-level node. What M2a binds but doesn't plan yet fails the plan, naming
  /// the part that plans it, never silently.
  mutating func planNode(_ node: BoundNode) async {
    switch node.meaning {
    case .keyword(let keyword):
      if ["INPUT", "CONST", "STATE", "SET"].contains(keyword.name) {
        planDeclaration(keyword.name, node)
      } else if let instruction = keyword.instruction {
        await planInstruction(instruction, node)
      } else if keyword.name == "STAGE" {
        // A stage is built only when it's needed (docs/wrappfile/instructions.md § "STAGE"),
        // and nothing at the top level can need one until stages are planned (M2c): ADD
        // from stage:// is refused until then.
        return
      } else if keyword.name == "LAUNCH" && node.syntax.body == nil {
        planLaunch(node.syntax)
      } else {
        let form = node.syntax.body == nil ? "" : "'s block"
        problems.append(
          Problem(
            check: "not-yet-supported",
            message: "\(keyword.name)\(form) is planned from \(keyword.milestone)",
            location: node.syntax.location))
      }
    case .custom(let name):
      problems.append(
        Problem(
          check: "not-yet-supported", message: "\(name): custom instructions are planned from M2d",
          location: node.syntax.location))
    case .unchecked(let name):
      problems.append(
        Problem(
          check: "not-yet-supported", message: "\(name) can't be planned yet",
          location: node.syntax.location))
    case .unknown:
      return
    }
  }

  /// `LAUNCH <program> [<argument>…]`: its first word the program, the rest its
  /// arguments, an option-looking word among them as written
  /// (docs/wrappfile/syntax.md § "Options" - before a LAUNCH's program), each text
  /// (docs/wrappfile/instructions.md § "LAUNCH" - its arguments are text). They're read as
  /// a launch reads them: a state or `${platform.…}` when the app is opened, so tagged as
  /// an expression (docs/execution-model.md § "When a value is known").
  mutating func planLaunch(_ node: Node) {
    scope.inLaunch = true
    defer { scope.inLaunch = false }
    var words: [JSONValue] = []
    var failed = false
    for item in node.items {
      var texts: [JSONValue]?
      switch item {
      case .word(let word):
        texts = launchArguments(word)
      case .option(let option):
        guard !words.isEmpty || failed else {
          problems.append(
            Problem(
              check: "unknown-option", message: "LAUNCH has no option --\(option.name)",
              location: option.location))
          return
        }
        texts = launchOption(option)
      }
      if let texts { words += texts } else { failed = true }
    }
    guard !failed else { return }
    guard let first = words.first else {
      problems.append(
        Problem(
          check: "wrong-argument-count", message: "LAUNCH needs a program",
          location: node.location))
      return
    }
    guard case .string(let program)? = first["value"] else {
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "LAUNCH's program is read when the app is opened here: a program worked out "
            + "at launch comes with M4", location: node.location))
      return
    }
    let path: String
    if program.hasPrefix("/") {
      path = URL(fileURLWithPath: program).standardizedFileURL.path(percentEncoded: false)
    } else {
      do {
        path = try AppPath.normalize(program)
      } catch {
        problems.append(
          Problem(check: "wrong-kind", message: "\(error)", location: node.location))
        return
      }
    }
    // The last LAUNCH reached wins (docs/wrappfile/instructions.md § "LAUNCH").
    launch = PlannedLaunch(program: path, arguments: Array(words.dropFirst()), at: node.location)
  }

  /// An option among a LAUNCH's arguments, as the word it was written as, tagged.
  mutating func launchOption(_ option: OptionItem) -> [JSONValue]? {
    switch option.value {
    case nil: return [["value": .string("--\(option.name)")]]
    case .word(let word): return launchArguments(word, prefix: "--\(option.name)=")
    case .expression(let expression):
      let prefix = TextPart.text("--\(option.name)=")
      guard let parsed = parsed(expression) else { return nil }
      return launchText([prefix, .value(parsed)]).map { [$0] }
    }
  }

  mutating func planInstruction(_ instruction: any WrappaInstruction.Type, _ bound: BoundNode)
    async
  {
    let node = bound.syntax
    let signature = instruction.signature
    guard let planned = use(of: bound) else { return }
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
    steps.append(
      PlannedStep(
        keyword: signature.keyword,
        options: use.options.map { .init(name: $0.name, value: $0.value) },
        arguments: use.arguments, at: node.location))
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
