import Foundation
import WrappaExtensionKit
import WrappaRuntime
import WrappaSyntax

/// Reading a recorded plan: its JSON form, `wrappa-plan/1`, back into a `Plan`
/// (docs/swift-api.md § "Checking and planning" - `Plan` is `Decodable`, for reading a
/// recorded one; docs/building/planning.md § "Its schema").
///
/// What the JSON holds is read back; what the planner keeps for building and the JSON
/// doesn't hold (what a step's programs resolved to beyond the plan's text, the run
/// order's triggers and watchers between steps, the stores each step reaches, what an
/// input allows) is left empty, so a decoded plan is for reading, never for building.
extension Plan: Decodable {
  public init(from decoder: any Decoder) throws {
    try self.init(json: JSONValue(from: decoder), codingPath: decoder.codingPath)
  }

  /// A plan from its JSON form; fails unless its `format` is `wrappa-plan/1`.
  package init(json: JSONValue) throws {
    try self.init(json: json, codingPath: [])
  }

  private init(json: JSONValue, codingPath: [any CodingKey]) throws {
    let read = PlanReader(codingPath: codingPath)
    guard json["format"]?.stringValue == "wrappa-plan/1" else {
      throw read.error(
        "not a wrappa-plan/1 plan: its format is \(json["format"]?.jsonText ?? "missing")")
    }
    let stages = try read.array(json["stages"], "stages").map { stage in
      let (steps, after) = try read.statements(stage["statements"], "statements")
      var planned = PlannedStage(
        name: stage["name"]?.stringValue, from: try read.from(stage["from"]), steps: steps)
      planned.after = after
      return planned
    }
    self.init(
      target: json["target"]?.stringValue, app: try read.app(json["app"]),
      inputs: json["inputs"]?.objectValue ?? [:], stages: stages,
      launch: try json["launch"].flatMap { $0 == .null ? nil : try read.launch($0) },
      warnings: try read.array(json["warnings"], "warnings").map(read.problem),
      wrappa: json["wrappa"]?.stringValue ?? "")
    self.stores = try read.array(json["stores"], "stores").map(read.store)
    self.signals = try read.array(json["signals"], "signals").map(read.signal)
    let (buildEnd, buildEndAfter) = try read.statements(
      json["build-end"]?["statements"], "build-end")
    self.buildEnd = buildEnd
    self.buildEndAfter = buildEndAfter
    if let top = json["top-level"], top != .null {
      self.topLevel = try read.statements(top["statements"], "top-level").after
    }
    if let space = json["space"], space != .null {
      self.space = PlannedSpace(
        volumes: try read.array(space["volumes"], "volumes").map { volume in
          PlannedSpace.Volume(
            name: try read.string(volume["volume"], "volume"),
            path: try read.string(volume["path"], "path"),
            purpose: try read.string(volume["for"], "for"),
            atLeast: Int64(try read.number(volume["at-least"], "at-least")))
        },
        unknown: try read.array(space["unknown"], "unknown").map {
          Int(try read.number($0["number"], "number"))
        })
    }
  }
}

/// Reads a plan's JSON, each failure a `DecodingError` naming what was wrong.
private struct PlanReader {
  let codingPath: [any CodingKey]

  func error(_ message: String) -> DecodingError {
    .dataCorrupted(.init(codingPath: codingPath, debugDescription: message))
  }

  func array(_ value: JSONValue?, _ name: String) throws -> [JSONValue] {
    guard let value, value != .null else { return [] }
    guard let items = value.arrayValue else { throw error("\(name) isn't an array") }
    return items
  }

  /// A handler: a program's copy, or a core module's handlers.
  func handler(_ value: JSONValue) throws -> PlannedHandler {
    do {
      return try PlannedHandler(json: value)
    } catch {
      throw self.error(error.message)
    }
  }

  func string(_ value: JSONValue?, _ name: String) throws -> String {
    guard let text = value?.stringValue else { throw error("\(name) isn't text") }
    return text
  }

  func number(_ value: JSONValue?, _ name: String) throws -> Double {
    guard let number = value?.numberValue else { throw error("\(name) isn't a number") }
    return number
  }

  func location(_ value: JSONValue?) throws -> (SourceLocation, [String]) {
    guard let value, let file = value["file"]?.stringValue else {
      throw error("a location has no file")
    }
    let location = SourceLocation(
      file: file, line: Int(value["line"]?.numberValue ?? 0),
      column: Int(value["column"]?.numberValue ?? 0))
    return (location, (value["via"]?.arrayValue ?? []).compactMap(\.stringValue))
  }

  func app(_ value: JSONValue?) throws -> PlannedApp {
    guard let value, value.objectValue != nil else { throw error("the plan has no app") }
    let executable = value["executable"]
    return PlannedApp(
      id: value["id"]?.stringValue, name: value["name"]?.stringValue,
      icon: value["icon"]?.stringValue, iconChecksum: nil,
      launcherRevision: executable?["launcher"]?.stringValue ?? "",
      entitlements: try array(value["entitlements"], "entitlements").compactMap(\.stringValue),
      executable: executable?["program"]?.stringValue)
  }

  func from(_ value: JSONValue?) throws -> PlannedStage.From? {
    guard let value, value != .null else { return nil }
    if let stage = value["stage"]?.stringValue { return .stage(stage) }
    if let path = value["path"]?.stringValue { return .path(path) }
    throw error("a stage's from is neither a stage nor a path")
  }

  /// Who's sent a registration's execute steps: its extension point's provider.
  static func provider(_ point: PlannedHandling.Point) -> Provider? {
    switch point {
    case .commandRunner: .commandRunner
    case .unpacker: .unpacker
    case .editor: .editor
    case .mountType: .mountType
    case .pathScheme, .watchable: nil
    }
  }

  /// A step's `handled-by`: the registered handlers that take part in it.
  func handlings(_ value: JSONValue) throws -> [PlannedHandling] {
    try array(value["handled-by"] ?? [], "handled-by").map { handling in
      guard let point = PlannedHandling.Point(rawValue: try string(handling["point"], "point"))
      else {
        throw error(
          "handled-by's point is unpacker, path-scheme, command-runner, editor or mount-type")
      }
      let handler: JSONValue? = handling["handler"] == .null ? nil : handling["handler"]
      var made = PlannedHandling(
        point: point, by: try string(handling["by"], "handled-by's by"),
        handler: try handler.map { try self.handler($0) },
        steps: try array(handling["statements"] ?? [], "handled-by's statements").map(self.step))
      made.place = try array(handling["place"] ?? [], "handled-by's place").map(self.step)
      made.remove = try array(handling["remove"] ?? [], "handled-by's remove").map(self.step)
      made.writes = try array(handling["writes"] ?? [], "handled-by's writes").compactMap(
        \.stringValue)
      made.typeName = handling["name"]?.stringValue
      made.replacesTarget = handling["replaces-target"]?.boolValue ?? false
      made.mountName = handling["as"]?.stringValue
      made.mountTarget = handling["target"]?.stringValue
      made.mountTargetReached = handling["target-reached"]
      // docs/extensions/extension-protocol.md § "The actions" - an execute step a
      // registration answered is sent as its provider, with no name, and run by its program;
      // a mount type's with the type's name.
      let name = made.typeName ?? ""
      let ownHandler = made.handler
      func provided(_ steps: inout [PlannedStep]) {
        for index in steps.indices where steps[index].execute != nil {
          if let provider = Self.provider(point) { steps[index].execute?.provider = provider }
          steps[index].execute?.name = name
          steps[index].handler = steps[index].handler ?? ownHandler
        }
      }
      provided(&made.steps)
      provided(&made.place)
      provided(&made.remove)
      made.url = handling["url"]?.stringValue
      made.needs = handling["needs"]
      made.destination = handling["destination"]?.stringValue
      made.source = handling["source"]?.stringValue
      made.level = handling["level"]?.intValue
      made.intoDestination = handling["into-destination"]?.boolValue ?? false
      made.calls = try array(handling["calls"] ?? [], "handled-by's calls").map(self.step)
      made.declared = try array(handling["declared"] ?? [], "handled-by's declared").map {
        call in
        var fields = call.objectValue ?? [:]
        let nodes = fields.removeValue(forKey: "nodes")?.numberValue ?? 1
        return DeclaredCall(call: .object(fields), nodes: Int(nodes))
      }
      return made
    }
  }

  /// An execute step: its use's keyword is the last of its via
  /// (docs/building/planning.md § "Its schema").
  func executeStep(_ value: JSONValue, input: JSONValue, at: SourceLocation, via: [String])
    throws -> PlannedStep
  {
    // docs/building/planning.md § "Its schema" - an execute step: its use's keyword is
    // the last of its via.
    var step = PlannedStep(
      keyword: via.last ?? "",
      options: try array(value["options"] ?? [], "options").map {
        PlannedStep.Option(name: try string($0["name"], "an option's name"), value: $0["value"])
      },
      arguments: [], at: at, via: via)
    step.execute = PlannedExecute(
      input: input, label: value["label"]?.stringValue, needs: value["needs"] ?? [:],
      calls: try array(value["calls"], "calls").map(self.step),
      process: value["process"]?.boolValue ?? false, ready: value["ready"]?.boolValue ?? false,
      stop: value["stop"].flatMap { $0 == .null ? nil : $0 },
      unknowns: try array(value["unknowns"], "unknowns"))
    step.execute?.declared = try array(value["declared"] ?? [], "declared").map { call in
      var fields = call.objectValue ?? [:]
      let nodes = fields.removeValue(forKey: "nodes")?.numberValue ?? 1
      return DeclaredCall(call: .object(fields), nodes: Int(nodes))
    }
    // The stages its needs read, built before it, as when planned.
    let needs = value["needs"] ?? [:]
    for path in (needs["mounts"]?.arrayValue ?? []).compactMap({ $0["source"]?.stringValue })
      + (needs["downloads"]?.arrayValue ?? []).compactMap({ $0["path"]?.stringValue })
    where StagePath.split(path) != nil {
      step.stageSources[path] = path
    }
    step.execute?.name = value["name"]?.stringValue ?? via.last ?? ""
    step.handledBy = try handlings(value)
    for (own, signal) in value["signals"]?.objectValue ?? [:] {
      let name = try string(signal["name"], "a signal's name")
      step.execute?.signals[own] = CodeSignal(
        name: name, key: name, schema: signal["schema"] ?? ["type": "object"])
    }
    if let key = value["key"] {
      step.keyed = true
      step.key = key.stringValue
    }
    return step
  }

  /// A build's statements (docs/building/planning.md § "Its schema" - `statements`): its
  /// nodes, each with the statements worked out while planning before it, as the points
  /// it reaches before it, and those after the last.
  func statements(_ value: JSONValue?, _ what: String) throws -> (
    steps: [PlannedStep], after: [PlannedPoint]
  ) {
    var steps: [PlannedStep] = []
    var pending: [PlannedPoint] = []
    for entry in try array(value, what) {
      // A TRIGGER or LAYER-HINT the plan keeps as a node has its own; one an ON's body ran
      // doesn't.
      if entry["when"]?.stringValue == "planned", let keyword = entry["keyword"]?.stringValue,
        !(keyword == "TRIGGER" && entry["arguments"]?.arrayValue?.isEmpty == false),
        !(keyword == "LAYER-HINT" && entry["body"] != .null)
      {
        let (at, via) = try location(entry["at"])
        pending.append(
          .statement(
            PlannedStatement(
              keyword: keyword, written: entry["written"]?.stringValue ?? keyword, at: at,
              via: via, decided: entry["decided"]?.stringValue,
              result: entry["result"] == .null ? nil : entry["result"])))
        continue
      }
      var node = try step(entry)
      node.before = pending
      pending = []
      steps.append(node)
    }
    return (steps, pending)
  }

  func step(_ value: JSONValue) throws -> PlannedStep {
    let (at, via) = try location(value["at"])
    if let input = value["execute"] {
      var step = try executeStep(value, input: input, at: at, via: via)
      step.written = value["written"]?.stringValue
      return step
    }
    var step = PlannedStep(
      keyword: try string(value["keyword"], "keyword"),
      options: try array(value["options"], "options").map {
        PlannedStep.Option(name: try string($0["name"], "an option's name"), value: $0["value"])
      },
      arguments: try array(value["arguments"], "arguments"), at: at, via: via)
    step.written = value["written"]?.stringValue
    if let body = value["body"], body != .null {
      // A build's LAYER-HINT lists its body as statements; a launch's blocks as nodes.
      step.body = try statements(body, "body").steps
    }
    if let branches = value["branches"] {
      step.branches = try array(branches, "branches").map {
        PlannedBranch(
          condition: $0["condition"].flatMap { $0 == .null ? nil : $0 },
          body: try array($0["body"], "body").map(self.step))
      }
    }
    step.condition = value["condition"]
    step.loopName = value["name"]?.stringValue
    step.list = value["list"]
    step.value = value["value"]
    step.unpacker = value["unpacker"]?.stringValue
    if let handler = value["handler"], handler != .null {
      step.handler = try self.handler(handler)
    }
    if let candidates = value["candidates"] {
      step.candidates = try array(candidates, "candidates").map {
        UnpackCandidate(
          by: try string($0, "a candidate"), extensions: [], magic: [], handler: nil)
      }
    }
    step.handledBy = try handlings(value)
    if let inner = value["statements"], inner != .null, value["keyword"] != nil {
      // docs/building/planning.md § "Its schema" - the use names its implementation, which
      // each execute step under it runs, so a step's key covers it as when planned.
      step.codeSteps = try statements(inner, "statements").steps.map { inner in
        var inner = inner
        if inner.execute != nil { inner.handler = step.handler }
        return inner
      }
    }
    step.asName = value["as"]?.stringValue
    step.rewrittenBy = try array(value["rewritten-by"], "rewritten-by").compactMap(\.stringValue)
    if let key = value["key"] {
      step.keyed = true
      step.key = key.stringValue
    }
    if let searchPath = value["search-path"] {
      step.searchPath = try array(searchPath, "search-path").compactMap(\.stringValue)
    }
    if let alive = value["alive"] {
      step.alive = try array(alive, "alive").map { entry in
        let (at, via) = try location(entry["at"])
        let kind: AliveEntry.Kind = entry["process"] != nil ? .process : .mount
        return AliveEntry(kind: kind, name: entry[kind.rawValue]?.stringValue, at: at, via: via)
      }
    }
    return step
  }

  /// A launch's node: a step's, with what only a launch's has, its `RUN`'s programs as
  /// written and its declarations' schemas, its blocks' nodes read the same way.
  func launchStep(_ value: JSONValue) throws -> PlannedStep {
    var step = try step(value)
    step.launchPrograms = value["programs"]?.arrayValue
    step.schema = value["schema"]
    for field in ["listens", "watcher", "path-schemes"] {
      if let given = value[field] { step.launchFields[field] = given }
    }
    if let body = value["body"], body != .null {
      step.body = try array(body, "body").map(launchStep)
    }
    if let branches = value["branches"] {
      step.branches = try array(branches, "branches").map {
        PlannedBranch(
          condition: $0["condition"].flatMap { $0 == .null ? nil : $0 },
          body: try array($0["body"], "body").map(launchStep))
      }
    }
    return step
  }

  func launch(_ value: JSONValue) throws -> PlannedLaunch {
    // The JSON doesn't record where the LAUNCH is written.
    let at = SourceLocation(file: "", line: 0, column: 0)
    if let program = value["program"] {
      return PlannedLaunch(
        form: .program(
          path: try string(program["path"], "the launch's program"),
          arguments: try array(program["arguments"], "arguments")), at: at)
    }
    if let steps = value["statements"] {
      var launch = PlannedLaunch(
        form: .steps(
          try array(steps, "the launch's statements").map(launchStep),
          states: value["states"]?.objectValue ?? [:]), at: at)
      if let signals = value["signals"] {
        launch.signals = try array(signals, "the launch's signals").map(launchStep)
      }
      return launch
    }
    throw error("the launch is neither a program nor steps")
  }

  func problem(_ value: JSONValue) throws -> Problem {
    let at = value["at"].flatMap { $0 == .null ? nil : $0 }
    return Problem(
      check: try string(value["check"], "a warning's check"),
      message: try string(value["message"], "a warning's message"),
      location: try at.map { try location($0).0 })
  }

  func store(_ value: JSONValue) throws -> PlannedStore {
    guard let retention = value["retention"]?.stringValue.flatMap(StoreRetention.init),
      let sharedBy = value["shared-by"]?.stringValue.flatMap(StoreSharing.init)
    else { throw error("a store's retention or sharing isn't one wrappa has") }
    var lock: StoreLockKey?
    if let found = value["lock"], found != .null {
      guard let sharing = found["shared-by"]?.stringValue.flatMap(StoreSharing.init) else {
        throw error("a store's lock's sharing isn't one wrappa has")
      }
      lock = StoreLockKey(key: try string(found["key"], "a lock's key"), sharedBy: sharing)
    }
    return PlannedStore(
      names: try array(value["names"], "names").compactMap(\.stringValue),
      key: try string(value["key"], "a store's key"), retention: retention,
      sharedBy: sharedBy, lock: lock, launch: value["launch"]?.boolValue ?? false)
  }

  func signal(_ value: JSONValue) throws -> PlannedSignal {
    let name = try string(value["name"], "a signal's name")
    var triggers: [PlannedTrigger]?
    if let found = value["triggers"], found != .null {
      triggers = try array(found, "triggers").map { trigger in
        let (at, via) = try location(trigger["at"])
        return PlannedTrigger(
          signal: name, data: trigger["data"] ?? .null,
          afterStep: Int(try number(trigger["after-step"], "after-step")), at: at, via: via,
          key: name)
      }
    }
    return PlannedSignal(
      name: name, schema: value["schema"] ?? .null, triggers: triggers, key: name, watcher: nil)
  }
}
