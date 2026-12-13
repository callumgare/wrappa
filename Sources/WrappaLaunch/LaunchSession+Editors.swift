import Foundation
import WrappaExecutor
import WrappaExtensionKit

// An `EDIT` of a registered editor's options in a launch: its editor's steps, each
// execute step sent to the app's copy of its program as the editor's, with what's alive
// as it's sent.
// - docs/extensions/extension-points.md § "REGISTER EDITOR"
// - docs/extensions/executable-handlers.md § "Editors"
// - docs/extensions/extension-protocol.md § "The actions"
extension LaunchSession {
  /// The editor whose steps an `EDIT` is, if a registered one's.
  static func editor(of node: LaunchNode) -> JSONValue? {
    guard node.keyword == "EDIT", node.json["execute"] == nil else { return nil }
    return node.json["handled-by"]?.arrayValue?.first { $0["point"] == "editor" }
  }

  /// Runs an editor's steps in its `EDIT`'s place.
  func runEdited(_ node: LaunchNode, by handling: JSONValue) async throws(LaunchFailure)
    -> Flow
  {
    let handler = handling["handler"].flatMap { $0 == .null ? nil : $0 }
    let by = handling["by"]?.stringValue ?? ""
    // docs/extensions/extension-points.md § "REGISTER EDITOR" - a target known only when
    // reached must be in one of the launch's stores, checked before its editor's work is
    // sent; one that climbs out of the store's folder (`..`) isn't in it.
    if let tagged = node.arguments.first, tagged["expression"] != nil {
      let given = try value(tagged, at: node)
      guard let target = given.stringValue else {
        throw failure(node, "its target is a path, not \(given.kindName.withArticle)")
      }
      _ = try storePlace(try await resolvedPath(target, use: "app", at: node), node)
    }
    for json in handling["statements"]?.arrayValue ?? [] {
      if quitSignal != nil { return .quit }
      if let sideFailure { throw sideFailure }
      guard let handler, json["execute"] != nil else {
        let flow = try await run(LaunchNode(json))
        if flow != .next { return flow }
        continue
      }
      let step = LaunchNode(json).named(as: node.keyword)
      stepsStarted += 1
      let number = stepsStarted
      let temp = try handlerTemp(number, at: step)
      defer { try? FileManager.default.removeItem(at: temp) }
      let (_, context) = aliveContext(by: by, mounts: true)
      let work = try executeWork(
        step, handler: handler, number: number, temp: temp, context: context,
        provider: .editor)
      try await awaitWork(work, number: number, at: step)
    }
    return quitSignal != nil ? .quit : .next
  }
}
