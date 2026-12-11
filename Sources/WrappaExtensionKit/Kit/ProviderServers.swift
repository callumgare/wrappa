import Foundation

// How the kit answers each extension point's actions besides an instruction's
// (docs/extensions/extension-protocol.md § "The actions"): asking actions by running a
// body on a recording context, and `execute`, `download`, `run`, `watch` and `stop` by
// running it for real.

/// Runs a body as `describe` does: on a task of its own, which reading a value not known
/// yet cancels.
enum Recording {
  /// The first value not known yet the body read, or nil; and how it failed, if it did.
  static func run(_ body: @escaping @Sendable () async throws -> Void) async
    -> (unknown: String?, failure: (any Error)?)
  {
    let reads = UnknownReads()
    let failure: (any Error)? = await Task {
      do {
        try await UnknownReads.$current.withValue(reads) { try await body() }
        return nil
      } catch {
        return error
      }
    }.value
    return (reads.names.first, failure)
  }

  /// A `describe`'s answer once its bodies ran: in `lint`, a check's answer; in `plan`,
  /// `answer()`, or a refusal for a value read that isn't known yet.
  static func describeAnswer(
    subject: String, linting: Bool, unknown: String?, failure: (any Error)?,
    answer: () -> [String: JSONValue]
  ) throws -> [String: JSONValue] {
    if let unknown {
      if linting { return ["unchecked": true] }
      throw Refusal(
        "\(subject) reads \(unknown), which is only known when the step is reached, "
          + "outside its work: a step can't hold it")
    }
    if let failure { throw failure }
    return linting ? [:] : answer()
  }

  /// Refuses a use where a type can't be used, by itself
  /// (docs/extensions/executable-handlers.md § "Where it can be used").
  static func checkUsable(_ subject: String, usableIn: Set<Use>, in usedIn: Use) throws {
    guard !usableIn.contains(usedIn) else { return }
    let places = Use.allCases.filter(usableIn.contains).map(\.rawValue)
    throw Refusal(
      "\(subject) can only be used in a "
        + (places.isEmpty ? "nothing" : places.joined(separator: " or a ")))
  }

  /// The context a step's `execute` input carries: where it's used and its folder.
  static func context(_ input: JSONValue) -> RequestContext {
    var json: [String: JSONValue] = [:]
    if let usedIn = input["used-in"] { json["used-in"] = usedIn }
    if let folder = input["folder"] { json["folder"] = folder }
    // What a core module's body carried from when it was planned.
    if let carried = input["carried"] { json["carried"] = carried }
    return RequestContext(.object(json))
  }

  /// What an execute step's input keeps of a request's context.
  static func inputContext(_ context: RequestContext) -> [String: JSONValue] {
    var input: [String: JSONValue] = ["used-in": .string(context.usedIn.rawValue)]
    if let folder = context.json["folder"] { input["folder"] = folder }
    return input
  }

  /// A work context for an `execute` request.
  static func work(_ request: HandlerRequest, context: RequestContext, peer: any HandlerPeer)
    throws -> KitWorkContext
  {
    guard case .string(let tree)? = request.properties["tree"] else {
      throw Refusal("execute is given its tree")
    }
    let work = KitWorkContext.make(
      phase: request.phase == .launch ? .launch : .build, usedIn: context.usedIn,
      folder: context.folder, tree: URL(fileURLWithPath: tree),
      granted: request.properties["granted"] ?? [:], peer: peer)
    work.carried = context.json["carried"]?.objectValue ?? [:]
    return work
  }

  static func noAction(_ subject: String, _ request: HandlerRequest) -> Refusal {
    Refusal("\(subject) has no action \(request.action)")
  }

  static func linting(_ request: HandlerRequest) -> Bool { request.phase == .lint }

  /// A use from its JSON: options in order, each a name and maybe a value, and its
  /// arguments.
  static func use(options: JSONValue, arguments: JSONValue) -> InstructionUse {
    InstructionUse(
      options: (options.arrayValue ?? []).compactMap { option in
        guard let name = option["name"]?.stringValue else { return nil }
        return InstructionUse.GivenOption(name: name, value: option["value"])
      },
      arguments: arguments.arrayValue ?? [])
  }
}

// MARK: Mount types

struct MountTypeServer<MountType: WrappaMountType> {
  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    switch (request.action, request.phase) {
    case ("signature", _):
      let signature = Signature.declared(by: MountType(), name: MountType.name)
      var settings = signature.optionsSchema.objectValue ?? [:]
      if settings["required"]?.arrayValue?.isEmpty == true { settings["required"] = nil }
      // An array setting is a list however often it's given: no `wrappa:repeat`, an
      // option's alone (docs/extensions/extension-protocol.md § "Mount types").
      settings["properties"] = settings["properties"]?.objectValue.map { properties in
        .object(
          properties.mapValues {
            $0.objectValue.map { .object($0.filter { $0.key != "wrappa:repeat" }) } ?? $0
          })
      }
      return [
        "signature": [
          "settings": .object(settings),
          "used-in": .array(
            Use.allCases.filter(MountType.usableIn.contains).map { .string($0.rawValue) }),
          "replaces-target": .bool(MountType.replacesTarget),
        ]
      ]
    case ("describe", .lint?), ("describe", .plan?):
      return try await describe(request, peer: peer)
    case ("execute", .build?), ("execute", .launch?):
      let input = request.properties["input"] ?? [:]
      let context = Recording.context(input)
      let mount = try Self.mount(input["settings"], unknowns: false)
      let work = try Recording.work(request, context: context, peer: peer)
      if input["part"]?.stringValue == "remove" {
        try await mount.remove(work)
      } else {
        try await mount.place(work)
      }
      return [:]
    default:
      throw Recording.noAction(MountType.name, request)
    }
  }

  static func mount(_ settings: JSONValue?, unknowns: Bool) throws -> MountType {
    let mount = MountType()
    // A setting given as a list (an array's, however often it was written) fills its
    // repeating slot item by item.
    let options = (settings?.objectValue ?? [:]).sorted { $0.key < $1.key }.flatMap {
      setting -> [InstructionUse.GivenOption] in
      guard case .array(let items) = setting.value else {
        return [InstructionUse.GivenOption(name: setting.key, value: setting.value)]
      }
      return items.map { InstructionUse.GivenOption(name: setting.key, value: $0) }
    }
    try SlotFilling.fill(
      mount, from: InstructionUse(options: options, arguments: []), unknowns: unknowns,
      subject: MountType.name)
    return mount
  }

  private func describe(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    let context = RequestContext(request.properties["context"])
    try Recording.checkUsable(MountType.name, usableIn: MountType.usableIn, in: context.usedIn)
    let settings = request.properties["settings"] ?? [:]
    let mount = try Self.mount(settings, unknowns: true)
    let linting = Recording.linting(request)
    let phase: Phase = linting ? .lint : .plan
    // A core module's body reads the states, context and environment its work would get.
    let environment = (peer as? any HostingPeer)?.host.environment ?? [:]
    let place = KitRecordingContext(
      phase: phase, usedIn: context.usedIn, folder: context.folder, states: context.states,
      context: context.json, environment: environment)
    let remove = KitRecordingContext(
      phase: phase, usedIn: context.usedIn, folder: context.folder, states: context.states,
      context: context.json, environment: environment)
    // docs/extensions/extension-protocol.md § "Mount types" - asked again: its removal alone.
    let removalOnly = request.properties["part"]?.stringValue == "remove"
    let (unknown, failure) = await Recording.run {
      if !removalOnly { try await mount.place(place) }
      try await mount.remove(remove)
    }
    var input = Recording.inputContext(context)
    input["settings"] = settings
    return try Recording.describeAnswer(
      subject: MountType.name, linting: linting, unknown: unknown, failure: failure
    ) {
      var placing = input
      placing["part"] = "place"
      var removing = input
      removing["part"] = "remove"
      return [
        "place": .array(removalOnly ? [] : place.steps(input: .object(placing))),
        "remove": .array(remove.steps(input: .object(removing))),
        // At launch a mount writes outside the app, so it says it writes nothing there
        // (docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE").
        "writes": .array(
          context.usedIn == .launch ? [] : mount.writes.map(JSONValue.string)),
      ]
    }
  }
}

// MARK: Editors

struct EditorServer<Editor: WrappaEditor> {
  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    switch (request.action, request.phase) {
    case ("describe", .lint?), ("describe", .plan?):
      let context = RequestContext(request.properties["context"])
      let edit = Self.edit(request.properties, context: context)
      let linting = Recording.linting(request)
      let recorder = KitRecordingContext(
        phase: linting ? .lint : .plan, usedIn: context.usedIn, folder: context.folder,
        states: context.states, context: context.json,
        environment: (peer as? any HostingPeer)?.host.environment ?? [:])
      let editor = Editor()
      let (unknown, failure) = await Recording.run {
        try await editor.body(recorder, editing: edit)
      }
      var input = Recording.inputContext(context)
      for key in ["target", "options", "create"] { input[key] = request.properties[key] }
      return try Recording.describeAnswer(
        subject: "the editor", linting: linting, unknown: unknown, failure: failure
      ) { ["steps": .array(recorder.steps(input: .object(input)))] }
    case ("execute", .build?), ("execute", .launch?):
      let input = request.properties["input"] ?? [:]
      let context = Recording.context(input)
      let work = try Recording.work(request, context: context, peer: peer)
      try await Editor().body(work, editing: Self.edit(input.objectValue ?? [:], context: context))
      return [:]
    default:
      throw Recording.noAction("the editor", request)
    }
  }

  static func edit(_ properties: [String: JSONValue], context: RequestContext) -> EditorUse {
    EditorUse(
      target: properties["target"]?.stringValue ?? "",
      options: callOptions(properties["options"]),
      create: properties["create"]?.boolValue ?? false, context: context)
  }
}

// MARK: Unpackers

struct UnpackerServer<Unpacker: WrappaUnpacker> {
  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    switch request.action {
    case "match":
      let file = request.properties["file"]?.stringValue ?? ""
      let name =
        request.name ?? request.properties["name"]?.stringValue
        ?? URL(fileURLWithPath: file).lastPathComponent
      return ["matches": .bool(try await Unpacker.matches(URL(fileURLWithPath: file), name: name))]
    case "describe":
      let context = RequestContext(request.properties["context"])
      let unpacking = Self.unpacking(request.properties, context: context)
      let recorder = KitRecordingContext(
        phase: .plan, usedIn: context.usedIn, folder: context.folder)
      let unpacker = Unpacker()
      let (unknown, failure) = await Recording.run {
        try await unpacker.body(recorder, unpacking: unpacking)
      }
      var input = Recording.inputContext(context)
      for key in ["source", "destination"] { input[key] = request.properties[key] }
      return try Recording.describeAnswer(
        subject: "the unpacker", linting: false, unknown: unknown, failure: failure
      ) { ["steps": .array(recorder.steps(input: .object(input)))] }
    case "execute":
      let input = request.properties["input"] ?? [:]
      let context = Recording.context(input)
      let work = try Recording.work(request, context: context, peer: peer)
      try await Unpacker().body(
        work, unpacking: Self.unpacking(input.objectValue ?? [:], context: context))
      return [:]
    default:
      throw Recording.noAction("the unpacker", request)
    }
  }

  static func unpacking(_ properties: [String: JSONValue], context: RequestContext)
    -> Unpacking
  {
    Unpacking(
      source: properties["source"]?.stringValue ?? "",
      destination: properties["destination"]?.stringValue ?? "", context: context)
  }
}

// MARK: Path schemes

struct PathSchemeServer<Scheme: WrappaPathScheme> {
  /// Where a download's recording says it writes: never read, as its work is skipped.
  static var recordedTemp: URL { URL(fileURLWithPath: "/wrappa-temp-when-downloaded") }

  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    let path = request.properties["path"]?.stringValue ?? ""
    switch request.action {
    case "resolve":
      let context = RequestContext(request.properties["context"])
      let use = request.properties["use"]?.stringValue.flatMap(PathUse.init(rawValue:)) ?? .app
      let scheme = Scheme()
      switch try await scheme.resolve(path, use: use, context: context) {
      case .notMine:
        return ["path": .null]
      case .path(let resolved):
        return ["path": .string(resolved)]
      case .download:
        let recorder = KitRecordingContext(
          phase: .plan, usedIn: context.usedIn, folder: context.folder)
        let (unknown, failure) = await Recording.run {
          _ = try await scheme.download(path, into: Self.recordedTemp, recorder)
        }
        if let unknown { throw Refusal("\(Scheme.name)'s download reads \(unknown)") }
        if let failure { throw failure }
        let (needs, calls) = recorder.download()
        return ["path": .string(path), "needs": needs, "calls": .array(calls)]
      }
    case "download":
      guard let temp = request.properties["temp"]?.stringValue else {
        throw Refusal("download is given its temp folder")
      }
      let work = KitWorkContext.make(
        phase: request.phase == .launch ? .launch : .build,
        usedIn: request.phase == .launch ? .launch : .build, folder: nil, tree: nil,
        granted: request.properties["granted"] ?? [:], peer: peer)
      try await work.work("download") {}
      let file = try await Scheme().download(
        path, into: URL(fileURLWithPath: temp, isDirectory: true), work)
      return ["path": .string(file.path(percentEncoded: false))]
    default:
      throw Recording.noAction(Scheme.name, request)
    }
  }
}

// MARK: Command runners

struct CommandRunnerServer<Runner: WrappaCommandRunner> {
  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    switch (request.action, request.phase) {
    case ("resolve", _):
      let context = RequestContext(request.properties["context"])
      switch try await Runner().resolve(request.properties["command"] ?? .null, context: context)
      {
      case .notMine: return ["command": .null]
      case .rewrite(let command): return ["command": command]
      case .handle: return ["handle": true]
      }
    case ("describe", .lint?), ("describe", .plan?):
      let context = RequestContext(request.properties["context"])
      let run = Self.run(request.properties, context: context)
      let linting = Recording.linting(request)
      let recorder = KitRecordingContext(
        phase: linting ? .lint : .plan, usedIn: context.usedIn, folder: context.folder,
        isProcess: run.process != nil, states: context.states, context: context.json,
        environment: (peer as? any HostingPeer)?.host.environment ?? [:])
      let runner = Runner()
      let (unknown, failure) = await Recording.run {
        try await runner.body(recorder, running: run)
      }
      var input = Recording.inputContext(context)
      for key in ["command", "options", "process"] { input[key] = request.properties[key] }
      return try Recording.describeAnswer(
        subject: "the command runner", linting: linting, unknown: unknown, failure: failure
      ) {
        // docs/extensions/extension-protocol.md § "The actions" - a describe's warnings.
        var answer: [String: JSONValue] = ["steps": .array(recorder.steps(input: .object(input)))]
        if let warnings = recorder.answer(input: .object(input))["warnings"] {
          answer["warnings"] = warnings
        }
        return answer
      }
    case ("execute", .build?), ("execute", .launch?):
      let input = request.properties["input"] ?? [:]
      let context = Recording.context(input)
      let work = try Recording.work(request, context: context, peer: peer)
      var run = Self.run(input.objectValue ?? [:], context: context)
      run.timeLeft = request.properties["time-left"]?.numberValue
      try await Runner().body(work, running: run)
      return [:]
    case ("stop", _):
      let pid = request.properties["pid"]?.intValue ?? 0
      try await Runner().stop(request.properties["input"] ?? .null, pid: Int32(pid))
      return [:]
    default:
      throw Recording.noAction("the command runner", request)
    }
  }

  static func run(_ properties: [String: JSONValue], context: RequestContext) -> CommandUse {
    CommandUse(
      command: properties["command"] ?? .null, options: callOptions(properties["options"]),
      process: properties["process"], context: context)
  }
}
