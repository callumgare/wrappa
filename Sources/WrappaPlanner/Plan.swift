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
  /// allowed (docs/wrapp/input.md § "What it allows").
  package var inputAccess = Access()
  /// The stores the build and the launch use, each once, in the order first declared
  /// (docs/building/planning.md § "Its schema" - `stores`).
  public var stores: [PlannedStore] = []
  /// The signals whoever runs the build can follow, in the order each was first declared
  /// along the run order (docs/building/planning.md § "Its schema" - `signals`).
  public var signals: [PlannedSignal] = []
  /// The target's `ON BUILD END` steps, in the order they run: last-registered first
  /// (docs/wrapp/instructions.md § "`ON BUILD END`").
  public var buildEnd: [PlannedStatement] = []
  /// What the run order reaches after the last end step: the triggers its `SET`s make.
  package var buildEndAfter: [PlannedPoint] = []
  /// With a target, the top level's statements, which run first without a tree, so it
  /// isn't among `stages`; nil without one (docs/building/planning.md § "Its schema" -
  /// `top-level`).
  package var topLevel: [PlannedPoint]?
  /// The `ON`s that hear moments as the build runs.
  package var listeners: [PlannedListener] = []
  /// The disk space the build needs at least, by volume, and the steps it couldn't count;
  /// nil until estimated, as `lint` never does.
  /// docs/building/planning.md § "The space it needs"
  public var space: PlannedSpace?

  /// Every step, in the run order.
  public var steps: [PlannedStatement] { stages.flatMap(\.steps) }

  /// With a target, the top level's statements; nil without one
  /// (docs/building/planning.md § "Its schema" - `top-level`).
  public var topLevelStatements: [PlannedStatement]? { topLevel?.compactMap(\.statement) }
}

/// What the plan records of the app (docs/wrapp/instructions.md § "APP").
public struct PlannedApp: Sendable, Hashable {
  /// Its bundle id; `nil` when nothing gives one, which fails a build.
  public var id: String?
  public var name: String?
  /// Its icon, an any path (in the app, the Mac's, or a stage's), or `nil` for wrappa's
  /// generic icon.
  public var icon: String?
  /// `APP --icon-checksum`, pinning the icon; never the caller's icon's.
  public var iconChecksum: String?
  /// The launcher's revision, for an app whose executable is wrappa's launcher.
  public var launcherRevision: String
  /// The entitlements its `APP`s add up to, sorted.
  public var entitlements: [String]
  /// `APP --executable`'s program, a path in the app from `Contents/`, in the launcher's
  /// place; nil for wrappa's launcher (docs/wrapp/instructions.md § "APP").
  public var executable: String?
}

/// A stage as planned.
public struct PlannedStage: Sendable {
  /// Its name as its `STAGE` declares it, a module's through the module's name as the
  /// built `.wap` file calls it (`engine::base`); `nil` for the default build's top level.
  public var name: String?
  /// What it's built `FROM`: another stage, or a folder of the Mac's; `nil` for an empty
  /// tree.
  public var from: From?
  public var steps: [PlannedStatement]
  /// What the run order reaches before the stage starts, and at its end, after its last
  /// step: triggers reported there, watchers armed.
  package var before: [PlannedPoint] = []
  package var after: [PlannedPoint] = []

  /// Its statements in the run order: its nodes, and those worked out while planning
  /// where they were reached (docs/building/planning.md § "Its schema" - `statements`).
  public var statements: [PlannedStatement] { PlannedStatement.listed(steps, after: after) }

  /// What a stage starts from (docs/wrapp/instructions.md § "STAGE").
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
public struct PlannedStatement: Sendable, Hashable {
  /// Its keyword, in upper case.
  public var keyword: String
  /// Its line as written, continuation lines joined; a block's first line
  /// (docs/building/planning.md § "Its schema" - `written`).
  public var written: String?
  /// When it takes effect: worked out while planning, run by the build, or run at
  /// launch (docs/building/planning.md § "Its schema" - `when`).
  public var when: When = .built
  /// What an `IF` decided, or a `FOR`'s rounds, for one worked out while planning.
  public var decided: String?
  /// What a declaration or `SET` came to, when it isn't its expression as written, for
  /// one worked out while planning; a `PARAM`'s value.
  public var result: JSONValue?

  /// When a statement takes effect.
  public enum When: String, Sendable, Hashable {
    /// Worked out while planning: nothing runs.
    case planned
    /// Run by the build.
    case built
    /// Run when the app is opened.
    case launch
  }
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
  public var body: [PlannedStatement]?
  /// An `IF`'s or a `TRY`'s branches, in a launch.
  public var branches: [PlannedBranch]?
  /// A loop's condition (`WHILE`, `UNTIL`), tagged.
  public var condition: JSONValue?
  /// A `FOR`'s name, and its list, tagged.
  public var loopName: String?
  public var list: JSONValue?
  /// What follows `=`, tagged: a launch's `CONST`, `STATE` and `SET`.
  public var value: JSONValue?
  /// For a step that unpacks, which unpacker does: `wrappa` for wrappa's own; nil, with
  /// `candidates`, when it's decided when built (docs/building/planning.md § "Its schema").
  public var unpacker: String?
  /// The unpackers that could, newest first, when which does is decided when built.
  public var candidates: [UnpackCandidate]?
  /// The registered handlers that do part of it.
  /// docs/building/planning.md § "Its schema" - `handled-by`
  public var handledBy: [PlannedHandling] = []
  /// For a `RUN` or `START`, the command runners that rewrote its command, in order.
  /// docs/building/planning.md § "Its schema" - `rewritten-by`
  public var rewrittenBy: [String] = []
  /// The SHA-256 of each path scheme's program that resolved a path it reads, which its
  /// layer key holds; not in a plan's JSON.
  package var resolvedBy: [String] = []
  /// For a step registered unpackers could unpack: each level's unpackers that could, as
  /// its layer key holds them in place of which one does, so the key is the same whether
  /// that's chosen while planning or when built; not in a plan's JSON
  /// (docs/building/layers.md § "Build layers").
  package var unpackKey: JSONValue?
  /// Whether its layer key is worked out only when it's built: a download no checksum
  /// pins is keyed on what it got (docs/building/layers.md § "What a source adds to a key").
  public var keyWorkedOutWhenBuilt = false
  /// Its layer key, in hex, or nil when it's worked out when built
  /// (docs/building/layers.md § "Build layers" - every step has a key).
  public var key: String?
  /// Whether it's a step of a build that has a key: its JSON has `key`, hex or null
  /// (docs/building/planning.md § "Its schema").
  package var keyed = false
  /// The name its `AS` gives what it makes: a `START`'s process.
  public var asName: String?
  /// What's alive beside it as it starts, newest first, for a step of a build
  /// (docs/wrapp/processes-and-mounts.md § "Known when planning").
  public var alive: [AliveEntry]?
  /// The programs a step running a command uses outside macOS, as resolved
  /// (docs/isolation.md § "Programs a step uses").
  package var programs: [ResolvedProgram]?
  /// A step running a command: its `PATH` (docs/isolation.md § "The search path").
  public var searchPath: [String]?
  /// In a launch, a `RUN`'s programs as written, each `{"name", "path"}`, which the
  /// launcher looks for when the app is opened (docs/building/planning.md § "Its schema").
  package var launchPrograms: [JSONValue]?
  /// In a launch, what only some nodes have, by its field: an `ON`'s `listens`, a
  /// `SIGNAL`'s `ON` line's `watcher` (docs/building/planning.md § "Its schema").
  package var launchFields: [String: JSONValue] = [:]
  /// In a launch, the programs of the path schemes its `path-schemes` names, which the
  /// app holds, as it does the handlers of `handled-by`
  /// (docs/extensions/extension-protocol.md § "At launch").
  package var launchHandlers: [PlannedHandler] = []
  /// In a launch, a `CONST`'s, `STATE`'s or `SET`'s kind as a schema, which the launcher
  /// checks a value worked out when reached against:
  /// docs/building/planning.md § "Its schema".
  package var schema: JSONValue?
  /// The stores the step reaches, by the name it writes each under: its store mounts' and
  /// its `store://` paths' (docs/wrapp/stores.md § "Stores").
  package var stores: [String: PlannedStore] = [:]
  /// The folder a mount's relative source is in: its line's file's, in full.
  package var folder: String?
  /// Its mounts' `stage://` sources as written, each as the plan names it, the stage
  /// built first (docs/wrapp/paths.md § "`stage://`").
  package var stageSources: [String: String] = [:]
  /// What the run order reaches before the step: triggers reported there, watchers armed
  /// (docs/wrapp/states-and-signals.md § "Its signals").
  package var before: [PlannedPoint] = []
  /// The signals its options arm or wait for.
  package var signals: [StepSignal] = []
  /// For an end step, the stage that registered it and the body it's in.
  package var end: EndPlace?
  /// A code instruction's use, not expanded: its program, as the app holds it, and its
  /// steps (docs/building/planning.md § "Its schema" - a code instruction's use).
  public var handler: PlannedHandler?
  public var codeSteps: [PlannedStatement]?
  /// An execute step of a code instruction's use: what it asks the handler to do
  /// (docs/extensions/extension-protocol.md § "Statements").
  public var execute: PlannedExecute?

  public struct Option: Sendable, Hashable {
    public var name: String
    public var value: JSONValue?
  }

  /// The use its instruction is given, for running it.
  package var use: InstructionUse {
    InstructionUse(
      options: options.map { .init(name: $0.name, value: $0.value) }, arguments: arguments)
  }

  /// The steps it runs, in order: a `LAYER-HINT`'s body's, or itself; none for a
  /// `TRIGGER` or a `MOUNT`, which aren't steps.
  /// docs/wrapp/instructions.md § "LAYER-HINT", § "MOUNT"
  /// docs/wrapp/states-and-signals.md § "The builder's events"
  public var runnable: [PlannedStatement] { executed.filter(\.isStep) }

  /// What the builder runs, in order: its steps, and the `MOUNT`s among them, which place
  /// their mounts but aren't steps.
  package var executed: [PlannedStatement] {
    if let codeSteps { return codeSteps.flatMap(\.executed) }
    if execute != nil { return [self] }
    return switch keyword {
    case "LAYER-HINT": (body ?? []).flatMap(\.executed)
    case "TRIGGER": []
    default: [self]
    }
  }

  /// Whether it's a step: numbered, with its own events and layer key. A `MOUNT` isn't
  /// (docs/wrapp/instructions.md § "MOUNT"), nor a code instruction's use, whose
  /// steps are.
  package var isStep: Bool {
    if when == .planned { return false }
    if execute != nil { return true }
    return codeSteps == nil && !["MOUNT", "TRIGGER", "LAYER-HINT"].contains(keyword)
  }
}

/// What a `LAUNCH` records: one program and its arguments, or a block's steps
/// (docs/wrapp/instructions.md § "LAUNCH", § "The block form").
public struct PlannedLaunch: Sendable, Hashable {
  public enum Form: Sendable, Hashable {
    /// A path in the app, from `Contents/`, or an absolute path of the Mac's, and its
    /// arguments, each tagged.
    case program(path: String, arguments: [JSONValue])
    /// A block's nodes, and each state the target has at the build's end, which the
    /// launch starts from.
    case steps([PlannedStatement], states: [String: JSONValue])
  }

  public var form: Form
  public var at: SourceLocation
  /// A block's signals declared outside it that it names, each as a `SIGNAL` node
  /// (docs/building/planning.md § "Its schema").
  package var signals: [PlannedStatement] = []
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
  public var steps: [PlannedStatement]? {
    if case .steps(let steps, _) = form { steps } else { nil }
  }
}

/// Something wrong with a `.wap` file, or with what it was given: the check that found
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
    let numbers = stepNumbers
    for (index, stage) in stages.enumerated() {
      var position = 0
      stagesJSON.append([
        "name": stage.name.map(JSONValue.string) ?? .null, "from": stage.from?.json ?? .null,
        "statements": .array(
          Self.statementsJSON(stage.steps, after: stage.after) { _ in
            defer { position += 1 }
            return (numbers[index]?[position], position + 1)
          }),
      ])
    }
    var endPosition = 0
    let endStart = numbers.values.map(\.count).reduce(0, +)
    return [
      "format": "wrappa-plan/1",
      "wrappa": .string(wrappa),
      "target": target.map(JSONValue.string) ?? .null,
      "app": app.json,
      "inputs": .object(inputs),
      "stores": .array(stores.map(\.json)),
      "signals": .array(signals.map(\.json)),
      "stages": .array(stagesJSON),
      "top-level": topLevel.map {
        ["statements": .array(Self.statementsJSON([], after: $0) { _ in (nil, nil) })]
      } ?? .null,
      "build-end": [
        "statements": .array(
          Self.statementsJSON(buildEnd, after: buildEndAfter) { _ in
            endPosition += 1
            return (endStart + endPosition, endPosition)
          })
      ],
      "space": spaceJSON,
      "launch": launch?.json ?? .null,
      "warnings": .array(warnings.map(\.json)),
    ]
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
