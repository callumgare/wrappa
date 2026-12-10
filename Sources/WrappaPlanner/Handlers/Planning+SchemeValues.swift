import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// Registered path schemes' paths that aren't a step's own source (a watcher's, a code
// instruction's values), and a block scheme's download.
// - docs/wrappfile/paths.md § "Where a path can have a scheme"
// - docs/extensions/extension-points.md § "Downloading"
extension Planning {
  /// A value of a path's kind (or a list or map of them) with each path a registered scheme
  /// may claim resolved, before it's written in full: a `wrapp-relative-path` as a path in
  /// the app, a `host-relative-path` as where something is read from, an `any-path` as a
  /// path in the app or the Mac's. Its scheme's download, or the program that resolved it,
  /// is never the next step's: a value isn't a step's source. Nil when resolving fails,
  /// which is reported (docs/wrappfile/paths.md § "Where a path can have a scheme";
  /// docs/wrappfile/types.md § "Text with a meaning").
  mutating func schemesResolved(_ value: JSONValue, schema: Schema, at location: SourceLocation)
    async -> JSONValue?
  {
    switch value {
    case .array(let items):
      guard let item = schema.items else { return value }
      var resolved: [JSONValue] = []
      for each in items {
        guard let made = await schemesResolved(each, schema: item, at: location) else {
          return nil
        }
        resolved.append(made)
      }
      return .array(resolved)
    case .object(let fields):
      guard let json = schema.json["additionalProperties"], json.objectValue != nil else {
        return value
      }
      var resolved: [String: JSONValue] = [:]
      for (key, each) in fields {
        guard let made = await schemesResolved(each, schema: Schema(json: json), at: location)
        else { return nil }
        resolved[key] = made
      }
      return .object(resolved)
    case .string(let text):
      let use: PathUse
      switch schema.meaning {
      case .wrappRelativePath?, .anyPath?: use = .app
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

  /// Whether a value of this schema is, or holds, a path of a kind a scheme may claim.
  static func holdsPath(_ schema: Schema) -> Bool {
    if [.wrappRelativePath, .hostRelativePath, .anyPath].contains(schema.meaning) { return true }
    if let items = schema.items, holdsPath(items) { return true }
    if let json = schema.json["additionalProperties"], json.objectValue != nil {
      return holdsPath(Schema(json: json))
    }
    return false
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

  /// Whether a download's calls or steps hold a `TRIGGER`, which is reported: they're made
  /// only when the file isn't taken from the download cache, so the signal would be
  /// triggered by some builds and not others
  /// (docs/extensions/extension-protocol.md § "Resolving").
  mutating func refusedTrigger(
    in steps: [PlannedStep], useName: String, at location: SourceLocation
  ) -> Bool {
    func trigger(in steps: [PlannedStep]) -> PlannedStep? {
      for step in steps {
        if step.keyword == "TRIGGER" { return step }
        let inner =
          (step.body ?? []) + (step.branches ?? []).flatMap(\.body) + (step.codeSteps ?? [])
          + (step.execute?.calls ?? [])
        if let found = trigger(in: inner) { return found }
      }
      return nil
    }
    guard let found = trigger(in: steps) else { return false }
    let signal = found.arguments.first?.stringValue.map { " \($0)" } ?? ""
    refuse(
      useName,
      "its download triggers\(signal) (TRIGGER), but a download's calls and steps are made "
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
