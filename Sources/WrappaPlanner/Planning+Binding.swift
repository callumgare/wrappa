import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

extension Planning {
  /// A bound node's use of its instruction: its options and arguments as binding read
  /// them by their slots' kinds (docs/wrappfile/types.md § "A value in a word"), and paths
  /// written in full; with each option's and argument's location. Options its signature
  /// doesn't have (a command runner's, an editor's, a signal's fields) are left out, and
  /// returned, for the plan to refuse once the instruction has been asked.
  mutating func use(of bound: BoundNode) async -> PlannedUse? {
    var options: [InstructionUse.GivenOption] = []
    var optionLocations: [SourceLocation] = []
    var arguments: [JSONValue] = []
    var argumentLocations: [SourceLocation] = []
    var foreign: [BoundOption] = []
    var failed = false
    for option in bound.options {
      guard option.declared else {
        foreign.append(option)
        continue
      }
      var value: JSONValue?
      if let given = option.value {
        let slot = bound.form?.slots.first { $0.role == .option && $0.name == option.name }
        let schema = slot.map { $0.repeats ? ($0.schema.items ?? .any) : $0.schema } ?? .any
        guard
          let known = known(given, schema: schema, slot: "--\(option.name)", at: option.location)
        else {
          failed = true
          continue
        }
        value = known
        // docs/wrappfile/paths.md § "Where a path can have a scheme" - a mirror is read
        // from, as the URL it mirrors is.
        if let text = known.stringValue, [.url, .hostRelativePath].contains(schema.meaning) {
          guard let resolved = await schemePath(text, use: .source, at: option.location) else {
            failed = true
            continue
          }
          value = .string(resolved)
        }
      }
      options.append(.init(name: option.name, value: value))
      optionLocations.append(option.location)
    }
    for argument in bound.arguments {
      let schema =
        argument.slot.variadic ? (argument.slot.schema.items ?? .any) : argument.slot.schema
      guard
        let value = known(
          argument.value, schema: schema, slot: argument.slot.name, at: argument.location)
      else {
        failed = true
        continue
      }
      var written = value
      if let text = value.stringValue,
        let use: PathUse = [.wrappRelativePath, .anyPath].contains(schema.meaning)
          ? .app : schema.meaning == .hostRelativePath ? .source : nil
      {
        // docs/wrappfile/paths.md § "Where a path can have a scheme" - an any-path as a
        // path in the app or the Mac's (EDIT's file).
        guard
          let resolved = await schemePath(
            text, use: use, anywhere: schema.meaning == .anyPath, at: argument.location)
        else {
          failed = true
          continue
        }
        written = .string(resolved)
      }
      arguments.append(fullForm(written, schema: schema, at: argument.location))
      argumentLocations.append(argument.location)
    }
    if let raw = bound.syntax.raw {
      if let parts = rawParts(raw) {
        arguments.append(WrappaExtensionKit.RawCommand(parts: parts).json)
        argumentLocations.append(raw.location)
      } else {
        failed = true
      }
    }
    if failed { return nil }
    return PlannedUse(
      use: InstructionUse(options: options, arguments: arguments), options: optionLocations,
      arguments: argumentLocations, foreign: foreign)
  }

  /// A path a registered scheme may claim, resolved; a download one does recorded for the
  /// step (docs/extensions/extension-points.md § "Resolving"). Nil when resolving fails,
  /// which is reported.
  mutating func schemePath(
    _ text: String, use: PathUse, anywhere: Bool = false, at location: SourceLocation
  ) async -> String? {
    guard mayResolve(text, use: use) else { return text }
    guard let resolved = await resolvedPath(text, use: use, anywhere: anywhere, at: location)
    else { return nil }
    if let download = resolved.download { flow.handlings.append(download) }
    return resolved.path
  }

  /// Paths written in full (docs/building/planning.md - "Every path comes out in full
  /// form"): one of the Mac's absolute, one in the app normalized. One with a scheme stays
  /// as written (docs/wrappfile/types.md § "Text with a meaning" - a path with a scheme
  /// stays as written where it's given).
  mutating func fullForm(_ value: JSONValue, schema: Schema, at location: SourceLocation)
    -> JSONValue
  {
    guard let text = value.stringValue, !text.contains("://") else { return value }
    switch schema.meaning {
    case .hostRelativePath:
      return .string(HostPath.full(text, folder: folder))
    case .wrappRelativePath:
      do {
        return .string(try AppPath.normalize(text))
      } catch {
        problems.append(Problem(check: "wrong-kind", message: "\(error)", location: location))
        return value
      }
    default:
      return value
    }
  }
}

/// A node's use of its instruction, as planning reads it from binding.
struct PlannedUse {
  var use: InstructionUse
  /// Where each option is, in order.
  var options: [SourceLocation]
  /// Where each argument is, in order.
  var arguments: [SourceLocation]
  /// The options its signature doesn't have, someone else's.
  var foreign: [BoundOption]
}
