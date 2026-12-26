import WrappaExtensionKit

/// A core module's handlers' own requests, answered as a program's are: by the
/// responder, a refusal thrown, but a `call`'s, which its work looks at.
struct CorePeer: HostingPeer {
  let session: CoreHandlerSession
  let responder: (any HandlerResponder)?

  var host: any CoreWorkHost { session }

  func request(_ action: String, _ properties: [String: JSONValue]) async throws
    -> [String: JSONValue]
  {
    guard let responder else {
      throw Refusal("wrappa refused \(action): it answers none while the handler is only asked")
    }
    let key = session.asking(action)
    defer { session.answered(key) }
    do {
      return try await responder.answer(
        HandlerRequest(
          id: "h\(key)", provider: nil, action: action, phase: nil, name: nil,
          properties: properties))
    } catch {
      if action == "call" { return ["error": .string("\(error)")] }
      throw Refusal("wrappa refused \(action): \(error)")
    }
  }
}
