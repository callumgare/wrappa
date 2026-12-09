import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A plan: what building a target will run, and what it records, worked out before
/// anything runs (docs/building/planning.md).
public struct Plan: Sendable {
  /// The stage built, or `nil` for the default build.
  public var target: String?
  /// What the app is.
  public var app: PlannedApp
  /// The inputs the target read, each with the value it was read as: given, or its
  /// default; of its kind; a `host-relative-path` in full.
  /// See docs/building/planning.md § "Its schema".
  public var inputs: [String: JSONValue]
  /// The stages, in the run order.
  public var stages: [PlannedStage]
  /// What the app runs when it's opened, or `nil` for one with `APP --executable`.
  public var launch: PlannedLaunch?
  /// Warnings: worth knowing, not errors.
  public var warnings: [Problem]
  /// The revision of wrappa that planned it.
  public var wrappa: String
  /// What the build may reach because its inputs name it, besides what the caller
  /// allowed (docs/wrappfile/input.md § "What it allows").
  package var inputAccess = Access()
  /// The stores the build and the launch use, each once, in the order first declared
  /// (docs/building/planning.md § "Its schema" - `stores`).
  public var stores: [PlannedStore] = []

  /// Every step, in the run order.
  public var steps: [PlannedStep] { stages.flatMap(\.steps) }
}

/// What the plan records of the app (docs/wrappfile/instructions.md § "APP").
public struct PlannedApp: Sendable, Hashable {
  /// Its bundle id; `nil` when nothing gives one, which fails a build.
  public var id: String?
  public var name: String?
  /// Its icon, a path in the app, or `nil` for wrappa's generic icon.
  public var icon: String?
  /// The launcher's revision, for an app whose executable is wrappa's launcher.
  public var launcherRevision: String
  /// The entitlements its `APP`s add up to, sorted.
  public var entitlements: [String]
  /// `APP --executable`'s program, a path in the app from `Contents/`, in the launcher's
  /// place; nil for wrappa's launcher (docs/wrappfile/instructions.md § "APP").
  public var executable: String?
}

/// A stage as planned.
public struct PlannedStage: Sendable {
  /// Its name as its `STAGE` declares it, a module's through the module's name as the
  /// built Wrappfile calls it (`engine::base`); `nil` for the default build's top level.
  public var name: String?
  /// What it's built `FROM`: another stage, or a folder of the Mac's; `nil` for an empty
  /// tree.
  public var from: From?
  public var steps: [PlannedStep]

  /// What a stage starts from (docs/wrappfile/instructions.md § "STAGE").
  public enum From: Sendable, Hashable {
    /// Another stage, by its name as `name` gives one.
    case stage(String)
    /// A folder of the Mac's, its path in full, cloned as the stage's tree.
    case path(String)

    var json: JSONValue {
      switch self {
      case .stage(let name): ["stage": .string(name)]
      case .path(let path): ["path": .string(path)]
      }
    }
  }
}

/// A node as planned: in a build's stages a step as it will run, every value known; in a
/// launch, every value tagged (docs/building/planning.md § "Its schema").
public struct PlannedStep: Sendable, Hashable {
  /// Its keyword, in upper case.
  public var keyword: String
  /// Its options as written, each value read by its kind.
  public var options: [Option]
  /// Its arguments, as planned: paths in full.
  public var arguments: [JSONValue]
  /// Where it was written.
  public var at: SourceLocation
  /// The custom instructions it was expanded from, outermost first; empty for a node
  /// written where it is.
  public var via: [String] = []
  /// A block's nodes: a `LAYER-HINT`'s, or a loop's in a launch.
  public var body: [PlannedStep]?
  /// An `IF`'s or a `TRY`'s branches, in a launch.
  public var branches: [PlannedBranch]?
  /// A loop's condition (`WHILE`, `UNTIL`), tagged.
  public var condition: JSONValue?
  /// A `FOR`'s name, and its list, tagged.
  public var loopName: String?
  public var list: JSONValue?
  /// What follows `=`, tagged: a launch's `CONST`, `STATE` and `SET`.
  public var value: JSONValue?
  /// For a step that unpacks, which unpacker does: `wrappa` for wrappa's own.
  public var unpacker: String?
  /// Whether its layer key is worked out only when it's built: a download no checksum
  /// pins is keyed on what it got (docs/building/layers.md § "What a source adds to a key").
  public var keyWorkedOutWhenBuilt = false
  /// The name its `AS` gives what it makes: a `START`'s process.
  public var asName: String?
  /// What's alive beside it as it starts, newest first, for a step of a build
  /// (docs/wrappfile/processes-and-mounts.md § "Known when planning").
  public var alive: [AliveEntry]?
  /// The programs a step running a command uses outside macOS, as resolved
  /// (docs/isolation.md § "Programs a step uses").
  package var programs: [ResolvedProgram]?
  /// A step running a command: its `PATH` (docs/isolation.md § "The search path").
  public var searchPath: [String]?
  /// The stores the step reaches, by the name it writes each under: its store mounts' and
  /// its `store://` paths' (docs/wrappfile/stores.md § "Stores").
  package var stores: [String: PlannedStore] = [:]
  /// The folder a mount's relative source is in: its line's file's, in full.
  package var folder: String?
  /// Its mounts' `stage://` sources as written, each as the plan names it, the stage
  /// built first (docs/wrappfile/paths.md § "`stage://`").
  package var stageSources: [String: String] = [:]

  public struct Option: Sendable, Hashable {
    public var name: String
    public var value: JSONValue?
  }

  /// The use its instruction is given, for running it.
  package var use: InstructionUse {
    InstructionUse(
      options: options.map { .init(name: $0.name, value: $0.value) }, arguments: arguments)
  }

  /// The steps it runs, in order: a `LAYER-HINT`'s body's, or itself
  /// (docs/wrappfile/instructions.md § "LAYER-HINT").
  public var runnable: [PlannedStep] {
    keyword == "LAYER-HINT" ? (body ?? []).flatMap(\.runnable) : [self]
  }
}

/// A process or mount alive beside a step: its `AS` name, or nil for an unnamed one, and
/// where it was started or mounted.
public struct AliveEntry: Sendable, Hashable {
  public enum Kind: String, Sendable, Hashable {
    case process, mount
  }

  public var kind: Kind
  public var name: String?
  public var at: SourceLocation
  /// The custom instructions its line was expanded from.
  public var via: [String] = []
}

/// A branch of an `IF` or a `TRY` in a launch: its condition, tagged, or nil for an `ELSE`
/// or a `TRY`'s own body.
public struct PlannedBranch: Sendable, Hashable {
  public var condition: JSONValue?
  public var body: [PlannedStep]
}

/// What a `LAUNCH` records: one program and its arguments, or a block's steps
/// (docs/wrappfile/instructions.md § "LAUNCH", § "The block form").
public struct PlannedLaunch: Sendable, Hashable {
  public enum Form: Sendable, Hashable {
    /// A path in the app, from `Contents/`, or an absolute path of the Mac's, and its
    /// arguments, each tagged.
    case program(path: String, arguments: [JSONValue])
    /// A block's nodes, and each state the target has at the build's end, which the
    /// launch starts from.
    case steps([PlannedStep], states: [String: JSONValue])
  }

  public var form: Form
  public var at: SourceLocation
  /// A block not planned yet, by its place in the planning's list: a launch starts from
  /// the build's end, so it's planned once the target is.
  package var block: Int?

  /// The program, for one program.
  public var program: String? {
    if case .program(let path, _) = form { path } else { nil }
  }

  /// A program's arguments, each tagged as a launch's values are: `{"value": <text>}`, or
  /// `{"expression": …}` for one worked out when the app is opened.
  public var arguments: [JSONValue] {
    if case .program(_, let arguments) = form { arguments } else { [] }
  }

  /// A block's nodes.
  public var steps: [PlannedStep]? {
    if case .steps(let steps, _) = form { steps } else { nil }
  }
}

/// Something wrong with a Wrappfile, or with what it was given: the check that found
/// it (docs/cli.md § "Check ids"), a message, and where.
public struct Problem: Error, Sendable, Hashable, CustomStringConvertible {
  public var check: String
  public var message: String
  public var location: SourceLocation?

  public init(check: String, message: String, location: SourceLocation?) {
    self.check = check
    self.message = message
    self.location = location
  }

  public var description: String {
    guard let location else { return message }
    return "\(location.file):\(location.line):\(location.column): \(message)"
  }
}

extension SourceLocation {
  /// `at` in the plan's JSON.
  var json: JSONValue {
    ["file": .string(file), "line": .number(Double(line)), "column": .number(Double(column))]
  }
}

extension Plan {
  /// The plan's JSON form, `wrappa-plan/1` (docs/building/planning.md § "Its schema").
  public var json: JSONValue {
    var stagesJSON: [JSONValue] = []
    var unknown: [JSONValue] = []
    for (offset, run) in runOrder.enumerated() {
      let stage = stages[run.stage]
      // Nothing is counted yet, so every step's writes are unknown (M3 estimates).
      unknown.append([
        "number": .number(Double(offset + 1)),
        "stage": stage.name.map(JSONValue.string) ?? .null,
        "position": .number(Double(run.position + 1)),
        "of": .number(Double(stage.steps.flatMap(\.runnable).count)),
        "keyword": .string(run.step.keyword), "at": run.step.atJSON,
      ])
    }
    for stage in stages {
      stagesJSON.append([
        "name": stage.name.map(JSONValue.string) ?? .null, "from": stage.from?.json ?? .null,
        "steps": .array(stage.steps.map(\.json)),
      ])
    }
    return [
      "format": "wrappa-plan/1",
      "wrappa": .string(wrappa),
      "target": target.map(JSONValue.string) ?? .null,
      "app": app.json,
      "inputs": .object(inputs),
      "stores": .array(stores.map(\.json)),
      "signals": [],
      "stages": .array(stagesJSON),
      "build-end": ["steps": []],
      "space": ["volumes": [], "unknown": .array(unknown)],
      "launch": launch?.json ?? .null,
      "warnings": .array(warnings.map(\.json)),
    ]
  }

  /// What the app keeps as `Contents/Resources/wrappa/launch.json`: the parts of the plan
  /// the launcher reads (docs/building/planning.md § "Its schema").
  public var launchJSON: JSONValue {
    [
      "format": "wrappa-plan/1",
      "launch": launch?.json ?? .null,
      "stores": .array(stores.map(\.json)),
      "app": app.json,
    ]
  }

  /// The plan as JSON text, pretty-printed with sorted keys.
  public func jsonData() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(json)
  }

  /// The plan as text, a step a line, each with where it was written, a block's nodes
  /// indented under it (docs/building/planning.md).
  public var text: String {
    var lines: [String] = []
    for stage in stages {
      let indent = stage.name == nil ? "" : "  "
      if let name = stage.name {
        switch stage.from {
        case .stage(let parent)?: lines.append("STAGE \(name) FROM \(parent)")
        case .path(let path)?:
          lines.append("STAGE \(name) FROM \(PlannedStep.wordText(.string(path)))")
        case nil: lines.append("STAGE \(name)")
        }
      }
      for step in stage.steps { lines += step.lines(indent: indent) }
    }
    if let launch {
      let place = "    # \(launch.at.file):\(launch.at.line)"
      switch launch.form {
      case .program(let path, let arguments):
        let words = arguments.map(PlannedStep.taggedText).joined(separator: " ")
        lines.append("LAUNCH \(path)\(words.isEmpty ? "" : " " + words)" + place)
      case .steps(let steps, _):
        lines.append("LAUNCH" + place)
        for step in steps { lines += step.lines(indent: "  ") }
        lines.append("END")
      }
    }
    let count = steps.flatMap(\.runnable).count
    lines.append(
      count == 0
        ? "needs no space for steps"
        : "needs at least what \(count) step\(count == 1 ? "" : "s") write")
    return lines.joined(separator: "\n") + "\n"
  }
}

extension PlannedApp {
  var json: JSONValue {
    [
      "id": id.map(JSONValue.string) ?? .null,
      "name": name.map(JSONValue.string) ?? .null,
      "icon": icon.map(JSONValue.string) ?? .null,
      "executable": executable.map { ["program": .string($0)] }
        ?? ["launcher": .string(launcherRevision)],
      "entitlements": .array(entitlements.map(JSONValue.string)),
    ]
  }
}

extension Problem {
  var json: JSONValue {
    ["check": .string(check), "message": .string(message), "at": location?.json ?? .null]
  }
}

extension Plan {
  /// Every step in the order the build runs it, with its stage's place in `stages` and its
  /// place among its stage's steps: a stage's `FROM` first, and a stage a step adds from
  /// (`ADD stage://`) where that step is reached; a `LAYER-HINT`'s steps as the steps they
  /// are (docs/wrappfile/states-and-signals.md § "The run order").
  public var runOrder: [(stage: Int, position: Int, step: PlannedStep)] {
    var order: [(stage: Int, position: Int, step: PlannedStep)] = []
    var done: Set<Int> = []
    func index(of name: String) -> Int? { stages.firstIndex { $0.name == name } }
    func visit(_ stage: Int) {
      guard done.insert(stage).inserted else { return }
      if case .stage(let parent)? = stages[stage].from, let parent = index(of: parent) {
        visit(parent)
      }
      for (position, step) in stages[stage].steps.flatMap(\.runnable).enumerated() {
        for needed in step.stagesNeeded {
          if let needed = index(of: needed) { visit(needed) }
        }
        order.append((stage, position, step))
      }
    }
    if let last = stages.indices.last { visit(last) }
    for stage in stages.indices { visit(stage) }
    return order
  }
}

extension PlannedStep {
  /// The stage an `ADD stage://<stage>/…` step adds from, by its name in the plan.
  public var stageAddedFrom: String? {
    guard keyword == "ADD", let source = arguments.first?.stringValue,
      source.hasPrefix("stage://")
    else { return nil }
    return String(source.dropFirst("stage://".count).prefix { $0 != "/" })
  }

  /// The stages a step needs built before it: the one an `ADD` adds from, and those its
  /// mounts clone from, by their names in the plan.
  public var stagesNeeded: [String] {
    var names = stageAddedFrom.map { [$0] } ?? []
    for source in stageSources.values.sorted() {
      if let (stage, _) = StagePath.split(source), !names.contains(stage) { names.append(stage) }
    }
    return names
  }
}
