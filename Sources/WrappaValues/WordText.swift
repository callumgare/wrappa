import Foundation
import WrappaExtensionKit

/// A word read by the kind of the slot it's given to
/// (docs/wrapp/types.md § "A value in a word").
package enum WordText {
  /// How deep a value written as text may nest, as an expression may.
  package static let deepest = 64

  /// Text for a slot of text or of text with a meaning; JSON otherwise, and text for a slot
  /// of kind `any` when it isn't JSON. A word that isn't JSON, for a slot of another kind,
  /// is text, which the slot's kind then refuses.
  package static func read(_ text: String, as schema: Schema) -> JSONValue {
    if schema.takesText { return .string(text) }
    // Deeper than an expression may nest, it isn't read: whoever gave it is told so.
    guard JSONText.depth(of: text) <= deepest else { return .string(text) }
    return (try? JSONValue(json: text)) ?? .string(text)
  }

  /// Text a watcher found, for a slot of a kind: a number as a `FIELD` of that kind reads
  /// one (`05`, `+5`), and otherwise as a word written there
  /// (docs/wrapp/variables-and-signals.md § "Text a watcher found").
  package static func found(_ text: String, as schema: Schema) -> JSONValue {
    if ["number", "integer"].contains(schema.dereferenced.type), let number = number(text) {
      return .number(number)
    }
    return read(text, as: schema)
  }

  /// A number in text a watcher found, as Swift reads one, blanks around it ignored.
  package static func number(_ text: String) -> Double? {
    Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
  }
}

/// JSON text, scanned without reading it.
package enum JSONText {
  /// How deep the lists and objects in JSON text nest, at most, outside its strings.
  package static func depth(of text: String) -> Int {
    var depth = 0
    var deepest = 0
    var inString = false
    var escaped = false
    for character in text.unicodeScalars {
      if inString {
        if escaped {
          escaped = false
        } else if character == "\\" {
          escaped = true
        } else if character == "\"" {
          inString = false
        }
        continue
      }
      switch character {
      case "\"": inString = true
      case "[", "{":
        depth += 1
        deepest = max(deepest, depth)
      case "]", "}": depth -= 1
      default: break
      }
    }
    return deepest
  }
}
