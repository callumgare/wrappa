import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

extension BoundStatement {
  /// Whether its options are settings its signature doesn't declare, each its own: a
  /// `MOUNT`'s are its type's (docs/wrapp/instructions/mount.md § "MOUNT").
  var takesSettings: Bool {
    if case .keyword(let keyword) = meaning { return keyword.name == "MOUNT" }
    return false
  }
}

extension Planning {
  /// A bound node's use of its instruction: its options and arguments as binding read
  /// them by their slots' kinds (docs/wrapp/types.md § "A value in a word"), and paths
  /// written in full; with each option's and argument's location. Options its signature
  /// doesn't have (a command runner's, an editor's, a signal's fields) are left out, and
  /// returned, for the plan to refuse once the instruction has been asked.
  mutating func use(of bound: BoundStatement) async -> PlannedUse? {
    var options: [InstructionUse.GivenOption] = []
    var optionLocations: [SourceLocation] = []
    var arguments: [JSONValue] = []
    var argumentLocations: [SourceLocation] = []
    let foreign = bound.takesSettings ? [] : bound.options.filter { !$0.declared }
    var failed = false
    for option in bound.options where option.declared || bound.takesSettings {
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
        // docs/wrapp/paths.md § "Where a path can have a scheme" - a mirror is read
        // from, as the URL it mirrors is.
        if let text = known.stringValue, [.url, .hostRelativePath].contains(schema.meaning) {
          guard let resolved = await schemePath(text, use: .source, at: option.location) else {
            failed = true
            continue
          }
          value = .string(resolved)
          // docs/formats/plan.md § "Values" - a path span's value is the path in full;
          // only a path's kind has a span (a mirror's URL has none).
          if recordsRuns, Formatter.isPath(schema) {
            recorder.plannedPaths[option.location] = value
          }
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
        let use: PathUse = [.appRelativePath, .anyPath].contains(schema.meaning)
          ? .app : schema.meaning == .hostRelativePath ? .source : nil
      {
        // docs/wrapp/paths.md § "Where a path can have a scheme" - an any-path as a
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
      let full = fullForm(written, schema: schema, at: argument.location)
      // docs/formats/plan.md § "Values" - a path span's value is the path in full, as
      // planned.
      if recordsRuns, Formatter.isPath(schema) {
        recorder.plannedPaths[argument.location] = full
      }
      arguments.append(full)
      argumentLocations.append(argument.location)
    }
    if let raw = bound.syntax.raw {
      if let parts = rawParts(raw) {
        arguments.append(
          WrappaExtensionKit.RawCommand(parts: parts, isBlock: raw.block != nil).json)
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
  /// form"): one of the Mac's absolute, one in the app normalized, one with a scheme as
  /// written.
  mutating func fullForm(_ value: JSONValue, schema: Schema, at location: SourceLocation)
    -> JSONValue
  {
    GivenPaths.fullForm(value, meaning: schema.meaning, folder: folder) {
      problems.append(Problem(check: "wrong-kind", message: $0, location: location))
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
