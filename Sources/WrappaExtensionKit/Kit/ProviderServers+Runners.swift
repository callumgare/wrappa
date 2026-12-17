import Foundation

// How the kit answers a command runner's actions
// (docs/extensions/extension-protocol.md § "The actions"), as `ProviderServers.swift`
// answers the other extension points'.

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
        var answer: [String: JSONValue] = [
          "statements": .array(recorder.steps(input: .object(input)))
        ]
        if let warnings = recorder.answer(input: .object(input))["warnings"] {
          answer["warnings"] = warnings
        }
        return answer
      }
    case ("execute", .build?), ("execute", .launch?):
      let input = request.properties["input"] ?? [:]
      let context = Recording.context(input, sent: request.properties["context"])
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
