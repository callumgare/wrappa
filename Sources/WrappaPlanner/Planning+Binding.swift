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
  mutating func use(of bound: BoundNode) -> PlannedUse? {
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
        guard let known = known(given) else {
          failed = true
          continue
        }
        value = known
      }
      options.append(.init(name: option.name, value: value))
      optionLocations.append(option.location)
    }
    for argument in bound.arguments {
      guard let value = known(argument.value) else {
        failed = true
        continue
      }
      let schema =
        argument.slot.variadic ? (argument.slot.schema.items ?? .any) : argument.slot.schema
      arguments.append(fullForm(value, schema: schema, at: argument.location))
      argumentLocations.append(argument.location)
    }
    if let raw = bound.syntax.raw {
      var parts: [WrappaExtensionKit.RawCommand.Part] = []
      for part in raw.parts {
        switch part {
        case .text(let text): parts.append(.text(text))
        case .value(let expression, _):
          problems.append(notYet("${\(expression.text)}", expression.location))
          failed = true
        }
      }
      arguments.append(WrappaExtensionKit.RawCommand(parts: parts).json)
      argumentLocations.append(raw.location)
    }
    if failed { return nil }
    return PlannedUse(
      use: InstructionUse(options: options, arguments: arguments), options: optionLocations,
      arguments: argumentLocations, foreign: foreign)
  }

  /// A bound value when it's known; one with a `${…}` in it, or an expression, isn't until
  /// values come (M2b).
  mutating func known(_ value: BoundValue) -> JSONValue? {
    switch value {
    case .literal(let value): return value
    case .word(let word):
      _ = textOf(word)
      return nil
    case .expression(let expression):
      problems.append(notYet("an expression (\(expression.text))", expression.location))
      return nil
    }
  }

  /// A word's value for a slot: text for a slot of text, or of text with a meaning;
  /// otherwise read as JSON, and as text for a slot of any kind if it isn't JSON.
  func read(_ text: String, as schema: Schema) -> JSONValue {
    if schema.takesText { return .string(text) }
    if let value = try? JSONValue(json: text) { return value }
    return .string(text)
  }

  /// Paths written in full (docs/building/planning.md - "Every path comes out in full
  /// form"): one of the Mac's absolute, one in the app normalized.
  mutating func fullForm(_ value: JSONValue, schema: Schema, at location: SourceLocation)
    -> JSONValue
  {
    guard let text = value.stringValue else { return value }
    switch schema.meaning {
    case .hostRelativePath where !text.contains("://"):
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
