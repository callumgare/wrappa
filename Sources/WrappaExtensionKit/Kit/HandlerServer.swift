import Foundation

/// What carries a handler's own requests to wrappa while it answers `execute`,
/// `download` or `watch`: over descriptor 3, or in-process
/// (docs/extensions/extension-protocol.md § "The handler's requests").
package protocol HandlerPeer: Sendable {
  /// Sends a request with its action and properties, and gives the response's
  /// properties. A response with `error` is thrown, as a ``Refusal``, but a `call`'s,
  /// which answers `ok: false` with the call's `error` for the handler to look at.
  func request(_ action: String, _ properties: [String: JSONValue]) async throws
    -> [String: JSONValue]
}

/// Answers requests from kit types: the one server both transports drive, so a type
/// answers the same in a program as in-process:
/// docs/internals/handlers.md § "Two transports, one protocol" - two transports, one protocol type
package struct HandlerServer: Sendable {
  /// The types served.
  let handlers: [any WrappaHandler.Type]
  /// The program's revision, sent in `hello`'s reply.
  package let revision: String?
  /// Whether it serves one type alone, whatever name it's registered under.
  let alone: Bool
  /// The watches it's answering, which an `unwatch` ends.
  let watches = Watches()

  /// A program's types (`WrappaHandlerProgram`), each answering its own provider and name.
  package init(program: any WrappaHandlerProgram.Type) {
    self.init(handlers: program.handlers, revision: program.revision)
  }

  /// Types answering each its own provider and name: a program's, or a caller's
  /// in-process ones (docs/swift-api.md § "In-process handlers").
  package init(handlers: [any WrappaHandler.Type], revision: String?) {
    self.handlers = handlers
    self.revision = revision
    alone = false
  }

  /// One type, answering its provider whatever name it's registered under.
  package init(handler: any WrappaHandler.Type) {
    handlers = [handler]
    revision = handler.revision
    alone = true
  }

  /// Whether it has a type serving a provider and name.
  package func serves(_ provider: Provider, name: String?) -> Bool {
    (try? handler(for: provider, name: name)) != nil
  }

  /// A response was sent, so a watch waiting to follow its unwatch's may be answered.
  package func didSend(responseTo id: String) {
    watches.didSend(id)
  }

  /// The reply to wrappa's `hello`: the best version both speak, or a refusal.
  package func hello(offered: [String]) -> HandlerMessage.Hello {
    guard let chosen = offered.first(where: spokenProtocols.contains) else {
      return .refusal(
        "this handler speaks \(spokenProtocols.joined(separator: ", ")), and wrappa offered "
          + (offered.isEmpty ? "none" : offered.joined(separator: ", ")))
    }
    return .reply(protocol: chosen, revision: revision, serves: serves)
  }

  /// The types it serves, as its `hello`'s reply lists them: each by its provider, the
  /// name it answers (none for one served alone, which answers any) and its identity
  /// (docs/extensions/extension-protocol.md § "The handshake" - `serves`). Of a provider
  /// with no names, only the first type answers, so only it is listed; so too of two
  /// types with one name (in any case), as the program answers that name with the first.
  package var serves: [HandlerMessage.Served] {
    handlers.enumerated().compactMap { index, type in
      guard let provider = Self.provider(of: type) else { return nil }
      let shadowed = handlers[..<index].contains { earlier in
        Self.provider(of: earlier) == provider
          && (!provider.registersNames || alone
            || Self.name(of: earlier)?.lowercased() == Self.name(of: type)?.lowercased())
      }
      if shadowed { return nil }
      return HandlerMessage.Served(
        provider: provider,
        name: alone || !provider.registersNames ? nil : Self.name(of: type),
        type: HandlerMessage.Served.identity(of: type))
    }
  }

  /// The response to a request of wrappa's. Anything it can't answer is answered with
  /// an `error`: a provider, name, action or phase it doesn't have, or a body that fails.
  package func answer(_ request: HandlerRequest, peer: any HandlerPeer) async -> HandlerResponse {
    do {
      let properties = try await answering(request, peer: peer)
      return HandlerResponse(id: request.id, properties: properties)
    } catch let refusal as CoreRefusal {
      // A core module's own check id, which wrappa reads of a core module's handlers alone.
      var response = HandlerResponse.error(request.id, refusal.message)
      response.properties["check"] = .string(refusal.check)
      return response
    } catch {
      return .error(request.id, Self.message(error))
    }
  }

  private func answering(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    guard let provider = request.provider else {
      throw Refusal("a request of wrappa's names its provider")
    }
    let type = try handler(for: provider, name: request.name)
    switch type {
    case let instruction as any WrappaInstruction.Type:
      return try await Self.answer(instruction, request, peer: peer)
    case let tool as any WrappaTool.Type:
      return try await Self.answer(tool, request)
    case let watchable as any WrappaWatchable.Type:
      return try await Self.answer(watchable, request, peer: peer, watches: watches)
    case let mountType as any WrappaMountType.Type:
      return try await Self.answer(mountType, request, peer: peer)
    case let editor as any WrappaEditor.Type:
      return try await Self.answer(editor, request, peer: peer)
    case let unpacker as any WrappaUnpacker.Type:
      return try await Self.answer(unpacker, request, peer: peer)
    case let scheme as any WrappaPathScheme.Type:
      return try await Self.answer(scheme, request, peer: peer)
    case let runner as any WrappaCommandRunner.Type:
      return try await Self.answer(runner, request, peer: peer)
    default:
      throw Refusal("this program serves no \(provider)")
    }
  }

  private static func answer<Instruction: WrappaInstruction>(
    _ type: Instruction.Type, _ request: HandlerRequest, peer: any HandlerPeer
  ) async throws -> [String: JSONValue] {
    try await InstructionServer<Instruction>().answer(request, peer: peer)
  }

  private static func answer<Tool: WrappaTool>(_ type: Tool.Type, _ request: HandlerRequest)
    async throws -> [String: JSONValue]
  {
    try await ToolServer<Tool>().answer(request)
  }

  private static func answer<Watchable: WrappaWatchable>(
    _ type: Watchable.Type, _ request: HandlerRequest, peer: any HandlerPeer, watches: Watches
  ) async throws -> [String: JSONValue] {
    try await WatchableServer<Watchable>(watches: watches).answer(request, peer: peer)
  }

  private static func answer<MountType: WrappaMountType>(
    _ type: MountType.Type, _ request: HandlerRequest, peer: any HandlerPeer
  ) async throws -> [String: JSONValue] {
    try await MountTypeServer<MountType>().answer(request, peer: peer)
  }

  private static func answer<Editor: WrappaEditor>(
    _ type: Editor.Type, _ request: HandlerRequest, peer: any HandlerPeer
  ) async throws -> [String: JSONValue] {
    try await EditorServer<Editor>().answer(request, peer: peer)
  }

  private static func answer<Unpacker: WrappaUnpacker>(
    _ type: Unpacker.Type, _ request: HandlerRequest, peer: any HandlerPeer
  ) async throws -> [String: JSONValue] {
    try await UnpackerServer<Unpacker>().answer(request, peer: peer)
  }

  private static func answer<Scheme: WrappaPathScheme>(
    _ type: Scheme.Type, _ request: HandlerRequest, peer: any HandlerPeer
  ) async throws -> [String: JSONValue] {
    try await PathSchemeServer<Scheme>().answer(request, peer: peer)
  }

  private static func answer<Runner: WrappaCommandRunner>(
    _ type: Runner.Type, _ request: HandlerRequest, peer: any HandlerPeer
  ) async throws -> [String: JSONValue] {
    try await CommandRunnerServer<Runner>().answer(request, peer: peer)
  }

  /// The type serving a provider and name.
  private func handler(for provider: Provider, name: String?) throws -> any WrappaHandler.Type {
    let ofProvider = handlers.filter { Self.provider(of: $0) == provider }
    guard !ofProvider.isEmpty else { throw Refusal("this program serves no \(provider)") }
    // An unpacker, an editor and a command runner register no name: an unpacker's
    // `match` has a `name` of its own, the archive's.
    if alone || !provider.registersNames { return ofProvider[0] }
    guard
      let found = ofProvider.first(where: { type in
        Self.name(of: type).map { $0.uppercased() == name?.uppercased() } ?? (name == nil)
      })
    else {
      throw Refusal("this program serves no \(provider) \(name ?? "without a name")")
    }
    return found
  }

  package static func provider(of type: any WrappaHandler.Type) -> Provider? {
    switch type {
    case is any WrappaInstruction.Type: .instruction
    case is any WrappaTool.Type: .tool
    case is any WrappaWatchable.Type: .watchable
    case is any WrappaMountType.Type: .mountType
    case is any WrappaEditor.Type: .editor
    case is any WrappaUnpacker.Type: .unpacker
    case is any WrappaPathScheme.Type: .pathScheme
    case is any WrappaCommandRunner.Type: .commandRunner
    default: nil
    }
  }

  /// The name a type serves, for a provider whose registrations have names.
  package static func name(of type: any WrappaHandler.Type) -> String? {
    switch type {
    case let instruction as any WrappaInstruction.Type: instruction.keyword
    case let tool as any WrappaTool.Type: tool.name
    case let watchable as any WrappaWatchable.Type: watchable.keyword
    case let mountType as any WrappaMountType.Type: mountType.name
    case let scheme as any WrappaPathScheme.Type: scheme.name
    default: nil
    }
  }

  /// An error's text, as a response's `error` gives it.
  static func message(_ error: any Error) -> String {
    switch error {
    case let refusal as Refusal: refusal.message
    case let problems as UseProblems: problems.problems.map(\.message).joined(separator: "; ")
    default: "\(error)"
    }
  }
}

/// Answers an instruction's actions: `signature`, `describe` in `lint` and `plan`,
/// `execute` in `build` and `launch`:
/// docs/extensions/extension-protocol.md § "The actions"
struct InstructionServer<Instruction: WrappaInstruction> {
  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    switch (request.action, request.phase) {
    case ("signature", _):
      return ["signature": Instruction.signature.json]
    case ("describe", .lint?), ("describe", .plan?):
      return try await describe(request, linting: request.phase == .lint, peer: peer)
    case ("execute", .build?), ("execute", .launch?):
      return try await execute(request, peer: peer)
    case ("describe", _), ("execute", _):
      throw Refusal(
        "\(Instruction.keyword) isn't asked \(request.action) in \(request.phase?.rawValue ?? "no phase")"
      )
    default:
      throw Refusal("\(Instruction.keyword) has no action \(request.action)")
    }
  }

  /// A use's steps in `plan`, or a check's answer in `lint`
  /// (docs/extensions/extension-protocol.md § "The `lint` phase").
  private func describe(_ request: HandlerRequest, linting: Bool, peer: any HandlerPeer)
    async throws
    -> [String: JSONValue]
  {
    let context = request.properties["context"]
    let usedIn = context?["used-in"]?.stringValue.flatMap(Use.init(rawValue:)) ?? .build
    try Self.checkUsable(in: usedIn)
    let options = request.properties["options"] ?? []
    let arguments = request.properties["arguments"] ?? []
    let instruction = try Instruction.make(
      Self.use(options: options, arguments: arguments), unknowns: true)
    let folder = context?["folder"]?.stringValue.map { URL(fileURLWithPath: $0) }
    let recorder = KitRecordingContext(
      phase: linting ? .lint : .plan, usedIn: usedIn, folder: folder,
      isProcess: request.properties["process"] != nil,
      states: context?["states"]?.objectValue ?? [:], context: context ?? [:],
      environment: (peer as? any HostingPeer)?.host.environment ?? [:])
    let reads = UnknownReads()
    // A task of its own, which reading a value not known yet cancels.
    let failure: (any Error)? = await Task {
      do {
        try await UnknownReads.$current.withValue(reads) { try await instruction.body(recorder) }
        return nil
      } catch {
        return error
      }
    }.value
    if let first = reads.names.first {
      // Reading a value not known yet ends the check.
      if linting { return ["unchecked": true] }
      throw Refusal(
        "\(Instruction.keyword) reads \(first), which is only known when the step is reached, "
          + "outside its work: a step or call can't hold it")
    }
    if let failure { throw failure }
    if linting { return [:] }
    var input: [String: JSONValue] = [
      "options": options, "arguments": arguments, "used-in": .string(usedIn.rawValue),
    ]
    if let folder = context?["folder"] { input["folder"] = folder }
    return recorder.answer(input: .object(input))
  }

  /// A step's work (docs/extensions/extension-protocol.md § "The actions" - `execute`).
  private func execute(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    let input = request.properties["input"] ?? [:]
    let usedIn = input["used-in"]?.stringValue.flatMap(Use.init(rawValue:)) ?? .build
    try Self.checkUsable(in: usedIn)
    let instruction = try Instruction.make(
      Self.use(options: input["options"] ?? [], arguments: input["arguments"] ?? []))
    guard case .string(let tree)? = request.properties["tree"] else {
      throw Refusal("execute is given its tree")
    }
    let context = KitWorkContext.make(
      phase: request.phase == .launch ? .launch : .build, usedIn: usedIn,
      folder: input["folder"]?.stringValue.map { URL(fileURLWithPath: $0) },
      tree: URL(fileURLWithPath: tree), granted: request.properties["granted"] ?? [:],
      peer: peer)
    context.carried = input["carried"]?.objectValue ?? [:]
    try await instruction.body(context)
    return [:]
  }

  /// Refuses a use where the type can't be used, by itself
  /// (docs/extensions/executable-handlers.md § "Where it can be used").
  static func checkUsable(in usedIn: Use) throws {
    guard !Instruction.usableIn.contains(usedIn) else { return }
    let places = Use.allCases.filter(Instruction.usableIn.contains).map(\.rawValue)
    throw Refusal(
      "\(Instruction.keyword) can only be used in a "
        + (places.isEmpty ? "nothing" : places.joined(separator: " or a ")))
  }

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
