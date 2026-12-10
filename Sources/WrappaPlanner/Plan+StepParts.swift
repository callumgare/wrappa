import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A code instruction's program, as the app holds it: in `Resources/wrappa/handlers/`, in a
/// folder named by its SHA-256 (docs/building/planning.md § "Its schema").
public struct PlannedHandler: Sendable, Hashable {
  /// Its path in the app, from `Contents/`.
  public var program: String
  /// Its SHA-256, in hex: the file that runs, which the app's copy is named by.
  public var sha256: String
  /// What runs it when the app is built: the implementation its `REGISTER` read. Nil in
  /// a plan read back from JSON, which names only the app's copy.
  package var implementation: HandlerImplementation?

  public init(program: String, sha256: String) {
    self.program = program
    self.sha256 = sha256
  }

  package init(program: String, sha256: String, implementation: HandlerImplementation?) {
    self.program = program
    self.sha256 = sha256
    self.implementation = implementation
  }

  var json: JSONValue { ["program": .string(program), "sha256": .string(sha256)] }

  /// Two are the same handler when the app holds the same copy, however it was read.
  public static func == (left: PlannedHandler, right: PlannedHandler) -> Bool {
    left.program == right.program && left.sha256 == right.sha256
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(program)
    hasher.combine(sha256)
  }
}

/// An execute step: the input its handler's `execute` is sent, what `wrappa plan` calls
/// it, what its work needs and the instructions it calls, each planned
/// (docs/extensions/extension-protocol.md § "Steps").
public struct PlannedExecute: Sendable, Hashable {
  public var input: JSONValue
  public var label: String?
  public var needs: JSONValue
  public var calls: [PlannedStep]
  /// Whether it's the process a use run as one runs.
  public var process: Bool
  /// For a `START`: whether its work sends `ready`.
  public var ready: Bool
  /// For a `START`: what its handler's `stop` is sent.
  public var stop: JSONValue?
  /// In a launch: each `{"unknown": "<source text>"}` its input holds, with the
  /// expression it stands for (docs/extensions/extension-protocol.md § "At launch").
  public var unknowns: [JSONValue]
  /// Each call as its `describe` declared it, which the handler's `call` is compared
  /// with, and how many of `calls`' nodes it was planned into
  /// (docs/extensions/extension-protocol.md § "`call`: running an instruction").
  public var declared: [DeclaredCall] = []
  /// The signals its use declared, which its work may trigger, by the handler's own
  /// names.
  /// docs/extensions/extension-protocol.md § "`trigger`: a code instruction's signal"
  public var signals: [String: CodeSignal] = [:]
  /// The name its instruction was registered under, which its `execute` request carries.
  public var name = ""
  /// Whose execute step it is: a code instruction's, or an unpacker's, which its
  /// `execute` request is sent as (docs/extensions/extension-protocol.md § "The actions").
  package var provider: Provider = .instruction

  public init(
    input: JSONValue, label: String?, needs: JSONValue, calls: [PlannedStep], process: Bool,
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

/// A signal a code instruction's use declared: its name as the plan names it, which
/// declaration it is, and its data's schema.
public struct CodeSignal: Sendable, Hashable {
  public var name: String
  package var key: String
  public var schema: JSONValue

  package init(name: String, key: String, schema: JSONValue) {
    self.name = name
    self.key = key
    self.schema = schema
  }

  var json: JSONValue { ["name": .string(name), "schema": schema] }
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
  /// Its `START`'s or `MOUNT`'s keyword, options and arguments, as planned: what a step
  /// beside it has in its key (docs/wrappfile/processes-and-mounts.md § "Layers").
  package var node: JSONValue = .null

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
  public var body: [PlannedStep]
}

/// A registered handler that does part of a step, besides its own instruction: an
/// unpacker that unpacks what it adds, or a path scheme that downloads what it reads
/// (docs/building/planning.md § "Its schema" - `handled-by`).
public struct PlannedHandling: Sendable, Hashable {
  public enum Point: String, Sendable, Hashable {
    case unpacker
    case pathScheme = "path-scheme"
  }

  public var point: Point
  /// The registration, named as the text form names it (`zstd:2`, `Wrappfile:4`).
  public var by: String
  /// Its program, as the app would hold it; nil for a block.
  public var handler: PlannedHandler?
  /// The steps it takes part with, as its block or its `describe` gave them, part of this
  /// step. Their paths in the step's temporary folder start `/<step-temp>`, filled in when
  /// it runs (docs/building/planning.md § "Its schema" - `handled-by`).
  public var steps: [PlannedStep]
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

  package init(point: Point, by: String, handler: PlannedHandler?, steps: [PlannedStep]) {
    self.point = point
    self.by = by
    self.handler = handler
    self.steps = steps
  }

  var json: JSONValue {
    var json: [String: JSONValue] = [
      "point": .string(point.rawValue), "by": .string(by),
      "handler": handler?.json ?? .null, "steps": .array(steps.map(\.json)),
    ]
    if let needs, needs != [:] { json["needs"] = needs }
    if let url { json["url"] = .string(url) }
    if let destination { json["destination"] = .string(destination) }
    if let source { json["source"] = .string(source) }
    if let level {
      json["level"] = .number(Double(level))
      json["into-destination"] = .bool(intoDestination)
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
  package var steps: [Int: [PlannedStep]] = [:]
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

extension PlannedStep {
  /// The step as it runs, its temporary folder's place in the plan, `/<step-temp>`, given
  /// as the folder it is (docs/building/planning.md § "Its schema" - `handled-by`).
  package func replacingStepTemp(with folder: String) -> PlannedStep {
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

extension PlannedHandling {
  /// Its part in its step's layer key: what it runs and does, but not where it was
  /// registered (docs/building/layers.md § "Build layers").
  package var keyJSON: JSONValue {
    var json = self.json.objectValue ?? [:]
    json["by"] = nil
    json["steps"] = .array(steps.map(\.keyNode))
    return .object(json)
  }

  /// An unpacker's execute steps, as its program's `describe` answered them while the
  /// step was built: only execute steps, each run as a code instruction's is, part of the
  /// step (docs/extensions/executable-handlers.md § "Unpackers").
  package static func answeredWhenBuilt(
    _ answered: [JSONValue], handler: PlannedHandler, access: Access, folder: URL,
    at location: SourceLocation
  ) throws(HandlerAnswerProblem) -> [PlannedStep] {
    try answered.map { (answer) throws(HandlerAnswerProblem) -> PlannedStep in
      guard let input = answer["execute"] else {
        throw HandlerAnswerProblem(
          "its describe, asked as the step was built, answered a step that isn't an execute "
            + "step: \(answer.jsonText)")
      }
      let given = answer["needs"].flatMap { $0 == .null ? nil : $0 } ?? [:]
      guard given.objectValue != nil else {
        throw HandlerAnswerProblem("its describe answered needs that aren't an object")
      }
      for key in given.objectValue?.keys.sorted() ?? []
      where !["fs-access", "network-access"].contains(key) {
        throw HandlerAnswerProblem(
          "its describe, asked as the step was built, answered a step needing \(key), which "
            + "only fs-access and network-access may be then")
      }
      let needs = try checkedWhenBuilt(given, access: access, folder: folder)
      var step = PlannedStep(keyword: "", options: [], arguments: [], at: location, via: [])
      step.execute = PlannedExecute(
        input: input, label: answer["label"]?.stringValue, needs: needs, calls: [],
        process: false, ready: false, stop: nil, unknowns: [])
      step.execute?.provider = .unpacker
      step.handler = handler
      return step
    }
  }

  /// Needs answered as a step's built, checked as planning checks them
  /// (docs/extensions/extension-protocol.md § "What it needs"): each object with only its
  /// fields; an `fs-access` path of the Mac's written in full from the use's folder and
  /// allowed or pinned; a `network-access` URL allowed as a request wrappa makes, or
  /// pinned. Nothing unchecked reaches the step's sandbox, its network least of all.
  static func checkedWhenBuilt(_ needs: JSONValue, access: Access, folder: URL)
    throws(HandlerAnswerProblem) -> JSONValue
  {
    var checked: [String: JSONValue] = [:]
    for (kind, value) in needs.objectValue ?? [:] {
      guard let items = value.arrayValue, items.allSatisfy({ $0.objectValue != nil }) else {
        throw HandlerAnswerProblem("its \(kind) need is a list of objects")
      }
      var made: [JSONValue] = []
      for item in items {
        let fields = Planning.needFields[kind] ?? []
        if let unknown = item.objectValue?.keys.sorted().first(where: { !fields.contains($0) }) {
          throw HandlerAnswerProblem("a \(kind) need has no field \(unknown)")
        }
        if let given = item["checksum"], given.stringValue.flatMap({ Checksum($0) }) == nil {
          throw HandlerAnswerProblem("a \(kind) checksum is sha256:<64 hex digits>")
        }
        let pinned = item["checksum"] != nil
        if kind == "network-access" {
          guard let url = item["url"]?.stringValue, !url.isEmpty else {
            throw HandlerAnswerProblem("a network-access need is {\"url\", \"checksum\"?}")
          }
          guard pinned || access.allowsRequest(url) else {
            throw HandlerAnswerProblem(
              "its work needs to reach \(url), which nothing allows: allow it "
                + "(--allow-net-req), or pin it with its checksum")
          }
          made.append(item)
          continue
        }
        var item = item
        let program = item["program"]?.stringValue
        let path = item["path"]?.stringValue
        guard program != nil || path != nil, program?.isEmpty != true, path?.isEmpty != true
        else {
          throw HandlerAnswerProblem(
            "an fs-access need is {\"path\", \"checksum\"?} or {\"program\"}, as text")
        }
        if let path {
          guard !path.contains("://") else {
            throw HandlerAnswerProblem("fs-access is a file of the Mac's, not \(path)")
          }
          let full = HostPath.full(path, folder: folder)
          guard pinned || access.allows(URL(fileURLWithPath: full)) else {
            throw HandlerAnswerProblem(
              "its work needs to read \(full), which is outside the app, and nothing allows "
                + "reading it: allow its folder (--allow-path), or pin it with its checksum")
          }
          item = item.setting("path", .string(full))
        }
        made.append(item)
      }
      checked[kind] = .array(made)
    }
    return .object(checked)
  }
}

/// A handler's answer that can't be used.
package struct HandlerAnswerProblem: Error, Sendable, CustomStringConvertible {
  package var description: String

  package init(_ description: String) {
    self.description = description
  }
}

extension UnpackCandidate {
  /// Its part in its step's layer key: how it matches, and what it does at each level.
  package var keyJSON: JSONValue {
    [
      "extensions": .array(extensions.map(JSONValue.string)),
      "magic": .array(magic.map { .string($0.map { String(format: "%02x", $0) }.joined()) }),
      "handler": handler?.json ?? .null,
      "steps": .object(
        Dictionary(
          uniqueKeysWithValues: steps.map { ("\($0.key)", .array($0.value.map(\.keyNode))) })),
    ]
  }
}
