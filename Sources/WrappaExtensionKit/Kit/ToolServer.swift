import Foundation

/// Answers a tool's actions: `signature`, and `run`, sent only in the `tool` phase
/// (docs/extensions/extension-protocol.md § "The actions").
struct ToolServer<Tool: WrappaTool> {
  func answer(_ request: HandlerRequest) async throws -> [String: JSONValue] {
    switch request.action {
    case "run" where request.phase != .tool:
      throw Refusal("\(Tool.name) isn't asked run in \(request.phase?.rawValue ?? "no phase")")
    case "signature":
      let signature = Signature.declared(by: Tool(), name: Tool.name, returns: Tool.returns)
      var json: [String: JSONValue] = [
        "options": signature.optionsSchema, "arguments": signature.argumentsSchema,
      ]
      if let returns = Tool.returns { json["returns"] = returns.json }
      return ["signature": .object(json)]
    case "run":
      let tool = Tool()
      try SlotFilling.fill(
        tool,
        from: Recording.use(
          options: request.properties["options"] ?? [],
          arguments: request.properties["arguments"] ?? []),
        subject: Tool.name)
      let temp =
        request.properties["temp"]?.stringValue.map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.temporaryDirectory
      let value = try await tool.run(
        ToolContext(params: request.properties["params"]?.objectValue ?? [:], temp: temp))
      return ["value": value]
    default:
      throw Recording.noAction(Tool.name, request)
    }
  }
}
