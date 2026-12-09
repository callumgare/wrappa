import WrappaExtensionKit
import WrappaSyntax

/// Expressions parsed once, by where they're written.
struct ExpressionKey: Hashable {
  var text: String
  var location: SourceLocation

  init(_ expression: Expression) {
    text = expression.text
    location = expression.location
  }
}

// Working values out while planning: docs/wrappfile/value-expressions.md, and
// docs/wrappfile/types.md § "A value in a word".
extension Planning {
  /// An expression parsed: nil when it doesn't parse, which is reported once.
  mutating func parsed(_ expression: Expression) -> ValueExpression? {
    let key = ExpressionKey(expression)
    if let known = expressions[key] { return known }
    let result: ValueExpression?
    do {
      let (parsed, found) = try ExpressionParser.parse(expression)
      warnings += found
      result = parsed
    } catch {
      problems.append(error)
      result = nil
    }
    expressions[key] = .some(result)
    return result
  }

  /// An expression worked out; what's wrong with it is reported, and it's then unknown.
  mutating func evaluate(_ expression: Expression) -> Evaluated {
    guard let parsed = parsed(expression) else { return .unknown }
    return evaluate(parsed)
  }

  mutating func evaluate(_ expression: ValueExpression) -> Evaluated {
    do {
      return try Evaluator(scope).evaluate(expression)
    } catch {
      problems.append(error)
      return .unknown
    }
  }

  /// A word's value: a word that's exactly one `${…}` keeps its value's kind; one with
  /// `${…}` and anything else is text (docs/wrappfile/types.md § "A value in a word").
  mutating func value(of word: Word) -> Evaluated {
    if word.pieces.count == 1, case .value(let expression) = word.pieces[0] {
      return evaluate(expression)
    }
    return text(word.pieces)
  }

  /// Pieces of a word read as text, each value written as text.
  mutating func text(_ pieces: [Piece]) -> Evaluated {
    var parts: [TextPart] = []
    for piece in pieces {
      switch piece {
      case .text(let text): parts.append(.text(text))
      case .value(let expression):
        guard let parsed = parsed(expression) else { return .unknown }
        parts.append(.value(parsed))
      }
    }
    do {
      return try Evaluator(scope).text(parts)
    } catch {
      problems.append(error)
      return .unknown
    }
  }

  /// A value known when planned, as a build's step takes, checked against its slot's kind;
  /// nil when it's unknown or wrong, which is reported.
  /// See docs/execution-model.md § "When a value is known".
  mutating func known(
    _ evaluated: Evaluated, schema: Schema, slot: String, at location: SourceLocation
  ) -> JSONValue? {
    switch evaluated {
    case .unknown:
      return nil
    case .reached:
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "\(slot): a value known only when reached, in a build's step", location: location
        ))
      return nil
    case .value(let value):
      if let problem = schema.problem(with: value) {
        problems.append(
          Problem(check: "wrong-kind", message: "\(slot): \(problem)", location: location))
        return nil
      }
      return value
    }
  }

  /// A bound value worked out for its slot: a word written out was read by binding; one
  /// with `${…}`, or an expression, is worked out here and checked.
  mutating func known(
    _ value: BoundValue, schema: Schema, slot: String, at location: SourceLocation
  )
    -> JSONValue?
  {
    switch value {
    case .literal(let value):
      return value
    case .word(let word):
      // docs/wrappfile/syntax.md § "Handles and values" - a handle is written by its
      // name, bare, and a value read with `${…}`.
      if let handle = schema.handleKind {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "\(slot) takes a \(handle.rawValue), written by its name, bare: a ${…} reads "
              + "a value", location: word.location))
        return nil
      }
      return known(self.value(of: word), schema: schema, slot: slot, at: word.location)
    case .expression(let expression):
      return known(evaluate(expression), schema: schema, slot: slot, at: expression.location)
    }
  }

  /// A raw command's parts, each `${…}` worked out, and checked to be one the shell can be
  /// handed: a list outside quotes, never in them, and never an object
  /// (docs/wrappfile/syntax.md § "A raw command").
  mutating func rawParts(_ raw: WrappaSyntax.RawCommand) -> [WrappaExtensionKit.RawCommand.Part]? {
    var parts: [WrappaExtensionKit.RawCommand.Part] = []
    var failed = false
    for part in raw.parts {
      switch part {
      case .text(let text): parts.append(.text(text))
      case .value(let expression, let quoting):
        guard
          let value = known(
            evaluate(expression), schema: .any, slot: "${…}", at: expression.location)
        else {
          failed = true
          continue
        }
        let quoted = WrappaExtensionKit.RawCommand.Quoting(rawValue: quoting.rawValue) ?? .none
        if let problem = Self.unquotable(value, quoted) {
          problems.append(
            Problem(check: "value-not-quotable", message: problem, location: expression.location))
          failed = true
          continue
        }
        parts.append(.value(value, quoting: quoted))
      }
    }
    return failed ? nil : parts
  }

  /// Why a value can't be handed to the shell where it stands, or nil.
  static func unquotable(_ value: JSONValue, _ quoting: WrappaExtensionKit.RawCommand.Quoting)
    -> String?
  {
    switch value {
    case .object:
      return "an object can't be read into a command: nothing says how to write it"
    case .array(let items):
      if quoting != .none {
        return "a list can't be read into a command inside the shell's quotes: outside them, "
          + "each item is a word of its own"
      }
      if items.contains(where: { $0.arrayValue != nil || $0.objectValue != nil }) {
        return "a list of lists or objects can't be read into a command"
      }
      return nil
    default:
      return nil
    }
  }

  /// A `LAUNCH`'s argument as text: a word with no `${…}` is its text, a value read alone
  /// that's a number or a boolean is written as JSON writes it, a list is one argument
  /// for each item, and an object is an error (docs/wrappfile/instructions.md § "LAUNCH").
  mutating func launchArguments(_ word: Word, prefix: String = "") -> [String]? {
    if let literal = word.literal { return [prefix + literal] }
    if prefix.isEmpty, word.pieces.count == 1, case .value(let expression) = word.pieces[0] {
      guard case .value(let value) = evaluate(expression) else { return nil }
      do {
        if let items = value.arrayValue {
          var texts: [String] = []
          for item in items { texts.append(try Evaluator.text(of: item, at: expression.location)) }
          return texts
        }
        return [try Evaluator.text(of: value, at: expression.location)]
      } catch {
        problems.append(error)
        return nil
      }
    }
    guard case .value(.string(let text)) = self.text([.text(prefix)] + word.pieces) else {
      return nil
    }
    return [text]
  }
}
