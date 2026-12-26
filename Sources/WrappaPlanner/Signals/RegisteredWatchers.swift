import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A watcher of a registered watchable, as planned: its keyword as written, its name as
/// registered, its handler, its arguments tagged, its signature's fields and its needs as
/// checked, and the request context its `watch` is sent
/// (docs/extensions/protocol/actions.md § "Watching").
package struct RegisteredWatcher: Sendable, Hashable {
  /// As written, in upper case, an importer's namespace included: `NET::PORT-OPEN`.
  package var written: String
  /// As registered, in upper case, with no namespace: `PORT-OPEN`.
  package var name: String
  package var handler: PlannedHandler
  /// Each argument tagged: `{"value": …}`, or `{"expression": …}`, worked out as it's
  /// armed; in lint's plan, `{"unknown": …}`.
  package var arguments: [JSONValue]
  /// Its data's fields, as its signature gives them.
  package var fields: JSONValue
  package var needs: JSONValue
  /// `used-in`, `stage` and `folder`.
  package var context: JSONValue
}

// A watcher of a registered watchable: found by its keyword, a module's through its
// name; its arguments checked against its signature, its needs as an execute step's are.
// - docs/extensions/extension-points.md § "REGISTER WATCHABLE"
// - docs/extensions/protocol/actions.md § "Watching"
extension Planning {
  /// A registered watchable's watcher: nil when no watchable is registered by its
  /// keyword here; `.some(nil)` when it's wrong, which is reported.
  mutating func registeredWatcher(_ written: WatcherWords) async -> PlannedWatcher?? {
    guard let registration = watchableRegistration(written.watchable) else { return nil }
    let signature: WatchableSignature
    let implementation: HandlerImplementation
    switch registration.signed {
    case .watchable(let program, let signed)?: (implementation, signature) = (program, signed)
    case .unsigned(_, let problem)?:
      problems.append(Problem(check: problem.check, message: problem.message, location: written.at))
      return .some(nil)
    default:
      return .some(nil)
    }
    let useName = "\(written.watchable) (registered by \(registration.by))"
    let count = written.words.count
    guard count >= signature.minimum, signature.maximum.map({ count <= $0 }) ?? true else {
      let most = signature.maximum.map { "\($0)" } ?? "any number of"
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "\(useName) takes "
            + (signature.minimum == signature.maximum
              ? "\(most)" : "\(signature.minimum) to \(most)")
            + " arguments, and is given \(count)", location: written.at))
      return .some(nil)
    }
    guard let arguments = watcherArguments(written, signature, useName: useName) else {
      return .some(nil)
    }
    guard let needs = await checkedNeeds(signature.needs, useName: useName, at: written.at)
    else { return .some(nil) }
    let watcher = RegisteredWatcher(
      written: written.watchable, name: registration.name ?? written.watchable,
      handler: Self.plannedHandler(implementation), arguments: arguments,
      fields: signature.fieldsJSON, needs: needs.json,
      context: [
        "used-in": flow.inLaunch ? "launch" : "build",
        "stage": flow.inLaunch ? .null : stage.map { .string(graph.stages[$0]!.display) } ?? .null,
        "folder": .string(Self.folderText(folder)),
      ])
    return .some(PlannedWatcher(kind: .registered(watcher), at: written.at))
  }

  /// The registration of a watchable by its keyword as written, through its modules'
  /// names (`NET::PORT-OPEN`), if one is visible here.
  private func watchableRegistration(_ written: String) -> Registration? {
    let parts = written.components(separatedBy: "::")
    let key = NameKey.value(Array(parts.dropLast()), "watchable", parts.last!.uppercased())
    let module = scope.file == 0 ? nil : instances[scope.file]?.names[key]
    guard let entry = scope.names[key] ?? module else { return nil }
    return visibleRegistrations(.watchable).first { registration in
      registration.file == entry.id.file
        && registration.node.syntax.location.line == entry.id.line
        && registration.node.syntax.location.column == entry.id.column
    }
  }

  /// Its arguments, each read as its schema's kind and checked, tagged; nil when one is
  /// of another kind, which is reported (`wrong-kind`).
  private mutating func watcherArguments(
    _ written: WatcherWords, _ signature: WatchableSignature, useName: String
  ) -> [JSONValue]? {
    var arguments: [JSONValue] = []
    for (index, word) in written.words.enumerated() {
      let schema =
        index < signature.arguments.count ? signature.arguments[index] : signature.rest ?? .any
      switch value(of: word) {
      case .value(let known):
        let read = known.stringValue.map { Kinds.read($0, as: schema) } ?? known
        if let problem = schema.problem(with: read) {
          problems.append(
            Problem(
              check: "wrong-kind",
              message: "\(useName)'s argument \(index + 1), \(word.text): \(problem)",
              location: word.location))
          return nil
        }
        arguments.append(["value": read])
      case .reached(let expression):
        arguments.append(["expression": expression])
      case .unknown:
        arguments.append(["unknown": .string(word.text)])
      }
    }
    return arguments
  }

  /// A registered watchable's fields, each with its kind, as its signature gives them.
  static func registeredFields(_ watcher: RegisteredWatcher) -> [(String, Schema)] {
    (watcher.fields["properties"]?.objectValue ?? [:]).sorted { $0.key < $1.key }.map {
      ($0.key, Schema(json: watcher.fields).part($0.value))
    }
  }
}
