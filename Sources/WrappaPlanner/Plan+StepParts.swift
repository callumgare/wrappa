import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// An execute step: the input its handler's `execute` is sent, what `wrappa plan` calls
/// it, what its work needs and the instructions it calls, each planned
/// (docs/extensions/protocol/actions.md § "Statements").
public struct PlannedExecute: Sendable, Hashable {
  public var input: JSONValue
  public var label: String?
  public var needs: JSONValue
  public var calls: [PlannedStatement]
  /// Whether it's the process a use run as one runs.
  public var process: Bool
  /// For a `RUN --detach`: whether its work sends `ready`.
  public var ready: Bool
  /// For a `RUN --detach`: what its handler's `stop` is sent.
  public var stop: JSONValue?
  /// In a launch: each `{"unknown": "<source text>"}` its input holds, with the
  /// expression it stands for (docs/extensions/protocol/messages.md § "At launch").
  public var unknowns: [JSONValue]
  /// Each call as its `describe` declared it, which the handler's `call` is compared
  /// with, and how many of `calls`' nodes it was planned into
  /// (docs/extensions/protocol/needs.md § "`call`: running an instruction").
  public var declared: [DeclaredCall] = []
  /// The events its work may trigger, as its instruction's signature lists them: each its
  /// data's schema.
  /// docs/extensions/protocol/needs.md § "`trigger`: an instruction's event"
  public var events: [String: JSONValue] = [:]
  /// The name its instruction was registered under, which its `execute` request carries.
  public var name = ""
  /// Whose execute step it is: a code instruction's, or an unpacker's, which its
  /// `execute` request is sent as (docs/extensions/protocol/actions.md § "The actions").
  package var provider: Provider = .instruction

  public init(
    input: JSONValue, label: String?, needs: JSONValue, calls: [PlannedStatement], process: Bool,
    ready: Bool, stop: JSONValue?, unknowns: [JSONValue]
  ) {
    self.input = input
    self.label = label
    self.needs = needs
    self.calls = calls
    self.process = process
    self.ready = ready
    self.stop = stop
    self.unknowns = unknowns
  }
}

/// A call as an execute step's `describe` declared it: its `instruction`, `options` and
/// `arguments`, as JSON, and how many nodes it was planned into (a custom instruction's
/// block may be several).
public struct DeclaredCall: Sendable, Hashable {
  public var call: JSONValue
  public var nodes: Int

  public init(call: JSONValue, nodes: Int) {
    self.call = call
    self.nodes = nodes
  }

  var json: JSONValue { call.setting("nodes", .number(Double(nodes))) }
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
  /// For a process a command runner runs itself, the runner, named as `handled-by` names
  /// it: a runner is told which of what's alive it runs.
  package var runBy: String?
  /// For a process, the `MOUNT`s of its `WITH`, in place as long as it is: each its target,
  /// as ``target`` is.
  package var mounts: [String?] = []
  /// The paths in the app its mount, or its process's mounts, write: a mount type's
  /// `writes`, or the target of one of wrappa's own (docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE").
  package var writes: [String] = []
  /// For a mount, its target as written: a module's type's `target` setting, nil for one
  /// with none.
  package var target: String?
  /// Its `RUN --detach`'s or `MOUNT`'s keyword, options and arguments, as planned: what a step
  /// beside it has in its key (docs/wrapp/processes-and-mounts.md § "Layers").
  package var node: JSONValue = .null
  /// The mounts of registered types it's or has in its `WITH`, last first: each its removal's
  /// id among what's kept to describe it again where it's removed
  /// (docs/extensions/protocol/actions.md § "Mount types").
  package var removals: [Int] = []
  /// The run that started or mounted it (docs/formats/plan.md § "A step's run").
  package var run: Int?

  package init(
    kind: Kind, name: String?, at: SourceLocation, via: [String] = [], node: JSONValue = .null
  ) {
    self.kind = kind
    self.name = name
    self.at = at
    self.via = via
    self.node = node
  }
}

/// A branch of an `IF` or a `TRY` in a launch: its condition, tagged, or nil for an `ELSE`
/// or a `TRY`'s own body.
public struct PlannedBranch: Sendable, Hashable {
  public var condition: JSONValue?
  public var body: [PlannedStatement]
}

/// A registered handler that does part of a step, besides its own instruction: an
/// unpacker that unpacks what it adds, or a path scheme that downloads what it reads
/// (docs/formats/plan.md § "Handlers a step uses" - `handled-by`).
public struct PlannedHandling: Sendable, Hashable {
  public enum Point: String, Sendable, Hashable {
    case unpacker
    case pathScheme = "path-scheme"
    case commandRunner = "command-runner"
    case editor
    case mountType = "mount-type"
    /// A registered watchable's: never a step's part, but registered as the others are.
    case watchable
  }

  public var point: Point
  /// The registration, named as the text form names it (`zstd:2`, `app.wap:4`).
  public var by: String
  /// Its program, as the app would hold it; nil for a block.
  public var handler: PlannedHandler?
  /// The steps it takes part with, as its block or its `describe` gave them, part of this
  /// step. Their paths in the step's temporary folder start `/<step-temp>`, filled in when
  /// it runs (docs/formats/plan.md § "Handlers a step uses" - `handled-by`).
  public var steps: [PlannedStatement]
  /// A path scheme's download: the path in full, and what its handler said it needs.
  package var url: String?
  package var needs: JSONValue?
  /// A block's download: where its steps write the file, in the step's temporary folder;
  /// an unpacker's: the folder it unpacks into.
  package var destination: String?
  /// An unpacker's: where the archive is put for it, in the step's temporary folder.
  package var source: String?
  /// An unpacker's: which `--unpack` it unpacks, from 0, and whether it unpacks into the
  /// step's own destination (the last, whole), or into a temporary folder.
  package var level: Int?
  package var intoDestination = false
  /// A path scheme's program's download: the calls its `resolve` answered, planned, and
  /// each as declared, which its `download`'s calls are compared with and run from, as an
  /// execute step's are (docs/extensions/protocol/actions.md § "Resolving").
  public var calls: [PlannedStatement] = []
  public var declared: [DeclaredCall] = []
  /// The stores and stages its needs reach, which its step gets as its own.
  package var stores: [String: PlannedStore] = [:]
  package var stageSources: [String: String] = [:]
  /// A mount type's: the steps that place the mount and those that remove it, in place of
  /// `steps`, and the paths in the tree they write (docs/extensions/protocol/actions.md
  /// § "Mount types").
  public var place: [PlannedStatement] = []
  public var remove: [PlannedStatement] = []
  public var writes: [String] = []
  /// A mount type's: its name as registered, which its execute steps are sent; whether it
  /// replaces its target, which its place steps may then ask wrappa to set aside; and a
  /// `MOUNT`'s `AS` name.
  /// See docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside".
  public var typeName: String?
  public var replacesTarget = false
  public var mountName: String?
  /// A mount type's `target` setting, a path in the app, which at build must not exist
  /// unless the type replaces its target (docs/extensions/extension-points.md
  /// § "REGISTER MOUNT-TYPE").
  public var mountTarget: String?
  /// A mount type's in a launch: the expression of its `target` setting, known only when
  /// reached, which the launcher checks is outside the app before its place steps run.
  package var mountTargetReached: JSONValue?
  /// For a mount type's use, its removal's id among what planning keeps to describe it again
  /// where it's removed (docs/extensions/protocol/actions.md § "Mount types").
  package var removal: Int?
  /// A mount type's, at build: the stores its settings name by `store://` paths, and
  /// whether what they hold is in its step's key (`rebuild-on-contents-change`, wrappa's
  /// own setting), as for a store mount (docs/extensions/extension-points.md
  /// § "REGISTER MOUNT-TYPE").
  package var settingStores: [String] = []
  package var rebuildOnContentsChange = true

  /// Every step it takes part with: a mount type's place and remove steps, any other's
  /// steps.
  package var allSteps: [PlannedStatement] { point == .mountType ? place + remove : steps }

  package init(point: Point, by: String, handler: PlannedHandler?, steps: [PlannedStatement]) {
    self.point = point
    self.by = by
    self.handler = handler
    self.steps = steps
  }

  var json: JSONValue {
    var json: [String: JSONValue] = [
      "point": .string(point.rawValue), "by": .string(by),
      "handler": handler?.json ?? .null,
    ]
    // docs/formats/plan.md § "Handlers a step uses" - a mount type's has place and remove in
    // place of steps.
    if point == .mountType {
      json["place"] = .array(place.map(\.json))
      json["remove"] = .array(remove.map(\.json))
      json["writes"] = .array(writes.map(JSONValue.string))
      json["replaces-target"] = .bool(replacesTarget)
      if let typeName { json["name"] = .string(typeName) }
      if let mountName { json["as"] = .string(mountName) }
      if let mountTarget { json["target"] = .string(mountTarget) }
      if let mountTargetReached { json["target-reached"] = mountTargetReached }
    } else {
      json["statements"] = .array(steps.map(\.json))
    }
    if let needs, needs != [:] { json["needs"] = needs }
    if let url { json["url"] = .string(url) }
    if let destination { json["destination"] = .string(destination) }
    if let source { json["source"] = .string(source) }
    if let level {
      json["level"] = .number(Double(level))
      json["into-destination"] = .bool(intoDestination)
    }
    if !declared.isEmpty {
      json["calls"] = .array(calls.map(\.json))
      json["declared"] = .array(declared.map(\.json))
    }
    return .object(json)
  }

  /// The text a step's temporary folder stands as in a plan: its real path is known only
  /// when the step runs.
  package static let stepTemp = "/<step-temp>"
}

/// An unpacker that could unpack a step's archive, when which one does is decided only
/// when it's built: how it matches, and what it does if it's chosen
/// (docs/extensions/extension-points.md § "Which one is used").
public struct UnpackCandidate: Sendable, Hashable {
  public var by: String
  package var extensions: [String]
  package var magic: [[UInt8]]
  package var handler: PlannedHandler?
  /// A block's steps, planned for each level it could unpack, and what its checks found,
  /// which fail the step only if it's chosen.
  package var steps: [Int: [PlannedStatement]] = [:]
  package var problems: [Int: [String]] = [:]
  /// The levels of the step's `--unpack` it's a candidate for, from 0.
  package var levels: Set<Int> = []
  /// A program's `${handler.…}`-like values for each level, sent with `describe` when it's
  /// chosen, and the folder its use's relative paths are in.
  package var values: [Int: [String: JSONValue]] = [:]
  package var folder: String?
  /// A program's `describe` context as the plan would send it, sent the same when it's
  /// chosen, so it answers as it would have while planning.
  package var context: JSONValue?

  package init(by: String, extensions: [String], magic: [[UInt8]], handler: PlannedHandler?) {
    self.by = by
    self.extensions = extensions
    self.magic = magic
    self.handler = handler
  }

  /// Whether it's matched by name or first bytes, not asked.
  package var hasMatchers: Bool { !extensions.isEmpty || !magic.isEmpty }

  /// Whether a name ends with one of its extensions, ignoring case.
  package func matches(name: String) -> Bool {
    UnpackerMatching.matches(name: name, extensions: extensions)
  }

  /// Whether a file's first bytes are one of its magics.
  package func matches(firstBytes: [UInt8]) -> Bool {
    UnpackerMatching.matches(firstBytes: firstBytes, magic: magic)
  }
}

extension PlannedStatement {
  /// The step as it runs, its temporary folder's place in the plan, `/<step-temp>`, given
  /// as the folder it is (docs/formats/plan.md § "Handlers a step uses" - `handled-by`).
  package func replacingStepTemp(with folder: String) -> PlannedStatement {
    func swap(_ value: JSONValue) -> JSONValue {
      switch value {
      case .string(let text):
        .string(text.replacingOccurrences(of: PlannedHandling.stepTemp, with: folder))
      case .array(let items): .array(items.map(swap))
      case .object(let fields): .object(fields.mapValues(swap))
      default: value
      }
    }
    var step = self
    step.arguments = arguments.map(swap)
    step.options = options.map { option in
      var option = option
      option.value = option.value.map(swap)
      return option
    }
    if var execute = step.execute {
      execute.input = swap(execute.input)
      execute.needs = swap(execute.needs)
      step.execute = execute
    }
    return step
  }
}

extension PlannedStatement {
  /// The stores it and its parts reach, by the name each writes it under, its own first.
  var storesReached: [String: PlannedStore] {
    parts.reduce(into: stores) { found, part in
      found.merge(part.storesReached) { first, _ in first }
    }
  }

  /// The `stage://` sources it and its parts mount, its own first.
  var stageSourcesReached: [String: String] {
    parts.reduce(into: stageSources) { found, part in
      found.merge(part.stageSourcesReached) { first, _ in first }
    }
  }
}

extension PlannedStatement {
  /// A command written as a block, its lines under the line its options are on
  /// (docs/wrapp/syntax.md § "A command as a block").
  func blockLines(indent: String) -> (head: String, rest: [String])? {
    guard let raw = arguments.lazy.compactMap(WrappaExtensionKit.RawCommand.init(json:)).first,
      raw.isBlock
    else { return nil }
    var line = self
    line.arguments = []
    let command = Self.launchCommandText(raw) ?? (try? raw.shellText()) ?? raw.json.jsonText
    let rest = command.split(separator: "\n", omittingEmptySubsequences: false).map {
      $0.isEmpty ? "" : indent + "  " + $0
    }
    let with = launchWith.map { nodes in
      [indent + "WITH"] + nodes.flatMap { $0.lines(indent: indent + "  ") }
    }
    return (line.headText, rest + (with ?? []) + [indent + "END"])
  }
}

extension PlannedStatement {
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
    // An execute step's calls are part of it: the stages they read are built before it.
    // A use's, a call's, are its steps'; a handled RUN's, its runner's steps'.
    for call in parts {
      for stage in call.stagesNeeded where !names.contains(stage) { names.append(stage) }
    }
    return names
  }

  /// The steps that are part of it: an execute step's calls, a code instruction's use's
  /// steps, and what handles it: a command runner's steps, a scheme's calls.
  var parts: [PlannedStatement] {
    (execute?.calls ?? []) + (codeSteps ?? []) + handledBy.flatMap { $0.steps + $0.calls }
  }
}
