import Foundation

/// A raw command as planned: pieces of text as written, and `${…}` values with where
/// they stood among the shell's quotes (docs/formats/plan.md § "A launch's nodes").
public struct RawCommand: Sendable, Hashable {
  public enum Part: Sendable, Hashable {
    case text(String)
    case value(JSONValue, quoting: Quoting)
  }

  /// Where a value stood among the shell's quotes.
  public enum Quoting: String, Sendable, Hashable {
    case none, double, single
    /// Inside `((…))` or `$((…))`: only a number can be written there.
    case arithmetic
  }

  public var parts: [Part]
  /// Whether it was written as a block, whose lines the shell runs until one fails
  /// (docs/wrapp/syntax.md § "A command as a block").
  public var isBlock: Bool

  public init(parts: [Part], isBlock: Bool = false) {
    self.parts = parts
    self.isBlock = isBlock
  }

  /// `/bin/sh`'s arguments to run its text.
  package func shellArguments(_ text: String) -> [String] {
    (isBlock ? ["-e"] : []) + ["-c", text]
  }

  /// The command as JSON: `{"command": [<part>, …]}`, with `"block": true` for a block's.
  public var json: JSONValue {
    var fields: [String: JSONValue] = [
      "command": .array(
        parts.map { part in
          switch part {
          case .text(let text): .string(text)
          case .value(let value, let quoting):
            .object(["read": value, "quoted": .string(quoting.rawValue)])
          }
        })
    ]
    if isBlock { fields["block"] = true }
    return .object(fields)
  }

  public init?(json: JSONValue) {
    guard let parts = json["command"]?.arrayValue else { return nil }
    var read: [Part] = []
    for part in parts {
      if let text = part.stringValue {
        read.append(.text(text))
      } else if let value = part["read"], let quoted = part["quoted"]?.stringValue,
        let quoting = Quoting(rawValue: quoted)
      {
        read.append(.value(value, quoting: quoting))
      } else {
        return nil
      }
    }
    self.init(parts: read, isBlock: json["block"] == true)
  }

  /// The command as the shell gets it, each value quoted for where it stands, so the
  /// shell gets exactly the value (docs/wrapp/syntax.md § "A raw command").
  public func shellText() throws -> String {
    var text = ""
    for part in parts {
      switch part {
      case .text(let piece): text += piece
      case .value(let value, let quoting): text += try Self.quote(value, quoting)
      }
    }
    return text
  }

  private static func quote(_ value: JSONValue, _ quoting: Quoting) throws -> String {
    switch (value, quoting) {
    case (.array(let items), .none):
      return try items.map { try quote($0, .none) }.joined(separator: " ")
    case (.array, _), (.object, _), (.string, .arithmetic):
      throw RawCommandError.cantQuote(value.kindName)
    case (.string(let string), .none):
      return "'" + escapeSingle(string) + "'"
    case (.string(let string), .double):
      return escape(string) { "\"$`\\".unicodeScalars.contains($0) ? "\\" + String($0) : nil }
    case (.string(let string), .single):
      return escapeSingle(string)
    default:
      // A number, a boolean or null is written as JSON writes it.
      return value.jsonText
    }
  }

  private static func escapeSingle(_ string: String) -> String {
    escape(string) { $0 == "'" ? #"'\''"# : nil }
  }

  /// Text with some of its Unicode scalars replaced: the shell reads a quote as one whatever
  /// combining mark follows it, which would make them one `Character`.
  private static func escape(_ string: String, _ replace: (Unicode.Scalar) -> String?) -> String {
    var escaped = ""
    for scalar in string.unicodeScalars {
      escaped.unicodeScalars.append(contentsOf: (replace(scalar) ?? String(scalar)).unicodeScalars)
    }
    return escaped
  }
}

/// A value a raw command can't hold.
public enum RawCommandError: Error, Equatable, CustomStringConvertible {
  case cantQuote(String)

  public var description: String {
    switch self {
    case .cantQuote(let kind):
      "a \(kind) can't be written into a command here: nothing says how to write it"
    }
  }
}
