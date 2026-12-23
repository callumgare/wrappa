import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// Registered path schemes' paths that aren't a step's own source (a watcher's, a code
// instruction's values), and a block scheme's download.
// - docs/wrapp/paths.md § "Where a path can have a scheme"
// - docs/extensions/extension-points.md § "Downloading"
extension Planning {
  /// A value of a path's kind (or a list or map of them) with each path a registered scheme
  /// may claim resolved, before it's written in full: a `app-relative-path` as a path in
  /// the app, a `host-relative-path` as where something is read from, an `any-path` as a
  /// path in the app or the Mac's. Its scheme's download, or the program that resolved it,
  /// is never the next step's: a value isn't a step's source. Nil when resolving fails,
  /// which is reported (docs/wrapp/paths.md § "Where a path can have a scheme";
  /// docs/wrapp/types.md § "Text with a meaning").
  /// A record's fields, through a kind a `$ref` names, by their own kinds, and a map's
  /// values, are resolved too (docs/wrapp/instructions/register.md § "REGISTER KIND" - in its lists'
  /// items and its fields' own records too).
  mutating func schemesResolved(
    _ value: JSONValue, schema given: Schema, at location: SourceLocation, depth: Int = 0
  ) async -> JSONValue? {
    guard depth <= Binder.deepest else { return value }
    let schema = given.dereferenced
    switch value {
    case .array(let items):
      guard let item = schema.items else { return value }
      var resolved: [JSONValue] = []
      for each in items {
        guard
          let made = await schemesResolved(each, schema: item, at: location, depth: depth + 1)
        else { return nil }
        resolved.append(made)
      }
      return .array(resolved)
    case .object(let fields):
      let properties = schema.json["properties"]?.objectValue ?? [:]
      let other = schema.json["additionalProperties"].flatMap {
        $0.objectValue == nil ? nil : schema.part($0)
      }
      var resolved: [String: JSONValue] = [:]
      for (key, each) in fields {
        guard let kind = properties[key].map(schema.part) ?? other else {
          resolved[key] = each
          continue
        }
        guard
          let made = await schemesResolved(each, schema: kind, at: location, depth: depth + 1)
        else { return nil }
        resolved[key] = made
      }
      return .object(resolved)
    case .string(let text):
      let use: PathUse
      switch schema.meaning {
      case .appRelativePath?, .anyPath?: use = .app
      case .hostRelativePath?: use = .source
      default: return value
      }
      guard
        let path = await valuePath(
          text, use: use, anywhere: schema.meaning == .anyPath, at: location)
      else { return nil }
      return .string(path)
    default:
      return value
    }
  }

  /// Whether a value of this schema is, or holds, a path of a kind a scheme may claim: in a
  /// list's items, a map's values, or a record's fields, through a kind a `$ref` names.
  static func holdsPath(_ given: Schema, depth: Int = 0) -> Bool {
    guard depth <= Binder.deepest else { return false }
    let schema = given.dereferenced
    if [.appRelativePath, .hostRelativePath, .anyPath].contains(schema.meaning) { return true }
    if let items = schema.items, holdsPath(items, depth: depth + 1) { return true }
    if let json = schema.json["additionalProperties"], json.objectValue != nil,
      holdsPath(schema.part(json), depth: depth + 1)
    {
      return true
    }
    let properties = schema.json["properties"]?.objectValue ?? [:]
    return properties.values.contains { holdsPath(schema.part($0), depth: depth + 1) }
  }

  /// A path that isn't a step's own source resolved, what resolving it adds to the step
  /// being planned put back as it was.
  mutating func valuePath(
    _ text: String, use: PathUse, anywhere: Bool, at location: SourceLocation
  ) async -> String? {
    guard mayResolve(text, use: use) else { return text }
    let saved = (flow.resolvedBy, flow.handlings)
    flow.resolvedBy = []
    let resolved = await resolvedPath(text, use: use, anywhere: anywhere, at: location)
    for sha256 in flow.resolvedBy where !flow.valueResolvedBy.contains(sha256) {
      flow.valueResolvedBy.append(sha256)
    }
    (flow.resolvedBy, flow.handlings) = saved
    return resolved?.path
  }

  /// Whether a download's calls or steps may trigger a signal, which is reported: a
  /// `TRIGGER`, or a code instruction whose execute step declares signals (its work may
  /// send `trigger`), wherever steps are kept (a body, a branch, a code instruction's steps
  /// and calls, a handler's steps and calls, a step's trigger points). They're made only
  /// when the file isn't taken from the download cache, so the signal would be triggered
  /// by some builds and not others (docs/extensions/extension-protocol.md § "Resolving").
  mutating func refusedTrigger(
    in steps: [PlannedStatement], useName: String, at location: SourceLocation
  ) -> Bool {
    func triggers(_ step: PlannedStatement) -> String? {
      if step.keyword == "TRIGGER" {
        return (step.arguments.first?.stringValue.map { " \($0)" } ?? "") + " (TRIGGER)"
      }
      if let signals = step.execute?.signals, !signals.isEmpty {
        let names = signals.values.map(\.name).sorted().joined(separator: ", ")
        return " \(names) (its code instruction's work may send trigger)"
      }
      for case .trigger(let point) in step.before {
        return " \(point.signal) (TRIGGER)"
      }
      return nil
    }
    func trigger(in steps: [PlannedStatement]) -> String? {
      for step in steps {
        if let found = triggers(step) { return found }
        let inner =
          (step.body ?? []) + (step.branches ?? []).flatMap(\.body) + (step.codeSteps ?? [])
          + (step.execute?.calls ?? []) + step.handledBy.flatMap { $0.steps + $0.calls }
        if let found = trigger(in: inner) { return found }
      }
      return nil
    }
    guard let found = trigger(in: steps) else { return false }
    refuse(
      useName,
      "its download triggers\(found), but a download's calls and steps are made "
        + "only when the file isn't taken from the download cache, so the signal would be "
        + "triggered by some builds and not others", at: location)
    return true
  }

  /// A block scheme's download, its steps planned where the path is read, given
  /// `${handler.…}` (docs/extensions/extension-points.md § "Downloading").
  mutating func blockDownload(
    _ full: String, registration: Registration, at location: SourceLocation
  ) async
    -> PlannedHandling
  {
    let scheme = registration.scheme!
    let name = RequestURL.name(of: full) ?? "download"
    let destination = "\(PlannedHandling.stepTemp)/\(scheme)-download/\(name)"
    let (made, found) = await plannedBlock(
      registration,
      values: [
        "action": "download", "path": .string(String(full.dropFirst(scheme.count + 3))),
        "url": .string(full), "destination": .string(destination),
      ])
    problems += found
    _ = refusedTrigger(
      in: made, useName: "the path scheme \(scheme) (\(registration.by))", at: location)
    var handling = PlannedHandling(
      point: .pathScheme, by: registration.by, handler: nil, steps: made)
    handling.url = full
    handling.destination = destination
    return handling
  }
}
