import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

extension Planning {
  /// A node's options and arguments, each value read by its slot's kind
  /// (docs/wrappfile/types.md § "A value in a word"), and paths written in full.
  mutating func bind(_ node: Node, to signature: Signature) -> (
    InstructionUse, [SourceLocation], [SourceLocation]
  )? {
    var options: [InstructionUse.GivenOption] = []
    var optionLocations: [SourceLocation] = []
    var arguments: [JSONValue] = []
    var argumentLocations: [SourceLocation] = []
    let argumentSlots = signature.arguments
    var failed = false
    for item in node.items {
      switch item {
      case .option(let option):
        let schema = signature.option(named: option.name)?.schema
        let itemSchema =
          signature.option(named: option.name)?.repeats == true ? schema?.items : schema
        var value: JSONValue?
        switch option.value {
        case nil: value = nil
        case .word(let word):
          guard let text = textOf(word) else {
            failed = true
            continue
          }
          value = read(text, as: itemSchema ?? .text)
        case .expression(let expression):
          problems.append(notYet("an expression (\(expression.text))", expression.location))
          failed = true
          continue
        }
        options.append(.init(name: option.name, value: value))
        optionLocations.append(option.location)
      case .word(let word):
        guard let text = textOf(word) else {
          failed = true
          continue
        }
        let slot =
          argumentSlots.indices.contains(arguments.count)
          ? argumentSlots[arguments.count] : argumentSlots.last
        let schema = slot.map { $0.variadic ? ($0.schema.items ?? .any) : $0.schema } ?? .text
        arguments.append(fullForm(read(text, as: schema), schema: schema, at: word.location))
        argumentLocations.append(word.location)
      }
    }
    if let raw = node.raw {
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
    if let assignment = node.assignment {
      problems.append(
        Problem(
          check: "not-yet-supported", message: "\(signature.keyword) takes no = value",
          location: assignment.location))
      failed = true
    }
    if failed { return nil }
    return (
      InstructionUse(options: options, arguments: arguments), optionLocations, argumentLocations
    )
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
