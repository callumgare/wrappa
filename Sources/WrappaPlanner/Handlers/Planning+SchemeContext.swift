import WrappaExtensionKit

extension Planning {
  /// What `resolve` may depend on, in the plan's phase: where it's used, and the states and
  /// what's alive as they stand (docs/extensions/extension-protocol.md § "The actions").
  func resolveContext(_ registration: Registration) -> [String: JSONValue] {
    var context: [String: JSONValue] = [
      "used-in": flow.inLaunch ? "launch" : "build",
      "stage": flow.inLaunch ? .null : stage.map { .string(graph.stages[$0]!.display) } ?? .null,
      "folder": .string(Self.folderText(folder)),
    ]
    if !flow.inLaunch {
      context["platform"] = [
        "arch": .string(request.mac.arch), "macos": .string(request.mac.macos),
      ]
      context["states"] = .object(codeStates(file: registration.file))
      context["alive"] = .array(codeAlive(""))
    } else if program.files.indices.contains(registration.file),
      program.files[registration.file].isModule
    {
      // A module's own states, which only its handlers set, are known when planned, in a
      // launch too (docs/extensions/extension-protocol.md § "The actions" - context).
      context["states"] = .object(codeStates(file: registration.file))
    }
    return context
  }
}
