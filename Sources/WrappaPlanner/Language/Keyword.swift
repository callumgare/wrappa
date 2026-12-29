import WrappaExtensionKit
import WrappaSyntax

/// A keyword of the language, as data: its line's shape in each form, the body contexts it may
/// be written in, and its slots, as `SlotDeclaration`s, the type code instructions derive,
/// so one checker serves both. See:
/// - docs/wrapp/syntax.md § "What a signature tells the parser"
/// - docs/wrapp/blocks-and-scope.md § "Body contexts"
package struct Keyword: Sendable {
  /// Its words, upper-case, joined by a space: `RUN`, `ON VAR CHANGE`, `REGISTER KIND`.
  package var name: String
  /// The body contexts it may be written in. A few rules narrow them further, as the binder
  /// checks (`STAGE` only outside every block, `REGISTER` and `USE` outside an `IF` or a
  /// loop, `PARAM` only first in a signature, `FIELD` only after a signal's `ON`).
  package var contexts: Set<BodyContext>
  /// Its forms, the first whose `matches` takes the line's words being the line's.
  package var forms: [KeywordForm]
  /// What its body is, when the line opens one.
  package var body: BodyRule = .none
  /// Whether it declares a name (`CONST`, `STORE`, `SIGNAL`, …), which a loop's body may not.
  package var declares = false
  /// The code instruction that does its work, for an instruction that does some.
  package var instruction: (any WrappaInstruction.Type)?

  /// Whether a body context takes it, whatever the blocks around narrow it by.
  /// `instructionBody`: the context is a `REGISTER INSTRUCTION`'s body, which holds what
  /// a stage holds, or what a launch holds, as its body decides
  /// (docs/wrapp/blocks-and-scope.md § "Body contexts").
  package func isTaken(in context: BodyContext, instructionBody: Bool) -> Bool {
    contexts.contains(context)
      || (instructionBody && context == .handler && contexts.contains(.launch))
  }

  /// Its words, upper-case.
  package var words: [String] { name.split(separator: " ").map(String.init) }

  /// The form a line is, from its words after the keyword's, options written `--name…`.
  package func form(for rest: [String]) -> KeywordForm {
    forms.first { $0.matches(rest) } ?? forms[0]
  }

  /// Whether its forms name what they declare first (`STORE <name>`), so a `RETURN` of it
  /// leaves the name out (docs/wrapp/instructions/return.md § "RETURN").
  package var namesFirst: Bool {
    forms.allSatisfy { $0.slots.first { $0.role != .option }?.name == "name" }
  }
}

/// Whether a line takes ` = <expression>`.
package enum Presence: Sendable {
  case never, optional, required
}

/// How a line's words are read, besides its slots.
package enum WordsRule: Sendable {
  /// Each word an argument, in order.
  case slots
  /// Not checked by binding: a watcher's words, which its watchable's signature says,
  /// checked when its signal is planned.
  case unchecked
  /// `<name> [FROM <stage or path>]`: `STAGE`'s.
  case stage
  /// `<name> IN`, before the list: `FOR`'s.
  case forLoop
  /// `<name> ON <watcher>`: a one-line `SIGNAL`'s, the watcher not checked yet.
  case signalLine
  /// `<path> [DIRECTLY]`: `USE`'s.
  case use
}

/// One form of a keyword's line: its shape, its slots and what else it takes.
package struct KeywordForm: Sendable {
  package var opensBody = false
  package var rest: RestKind = .words
  package var closings: [Closing] = []
  package var closedByEnd = true
  /// The leading option with which a raw command ends at its `AS <name>`.
  package var asNamesRawWith: String?
  package var wordsBeforeRest = 0
  /// Whether `THEN` and one statement may stand for its body (an `ON`'s).
  package var takesThen = false
  /// Whether its body is a raw command (`RUN` with none on its line).
  package var bodyIsRaw = false
  /// Its options and arguments.
  package var slots: [SlotDeclaration] = []
  package var words: WordsRule = .slots
  /// Whether it takes ` = <expression>`.
  package var assignment: Presence = .never
  /// Whether it may end with `AS <name>`, naming what it makes.
  package var named = false
  /// Whether options it doesn't declare are someone else's, checked later: a `TRIGGER`'s
  /// are its signal's fields, a `USE`'s its module's params, a watcher's its watchable's.
  package var openOptions = false
  /// For open options someone else declares that isn't known yet, why they're not
  /// checked: such a use is listed as unchecked.
  package var openOptionsUnchecked: String?
  /// Whether a line is this form, from its words after the keyword's.
  package var matches: @Sendable ([String]) -> Bool = { _ in true }

  /// The shape the parser reads a line of this form by, its keyword `words` long.
  package func shape(keywordWords: Int) -> LineShape {
    LineShape(
      keywordWords: keywordWords, opensBody: opensBody, rest: rest, closings: closings,
      closedByEnd: closedByEnd, asNamesRawWith: asNamesRawWith, wordsBeforeRest: wordsBeforeRest,
      takesThen: takesThen,
      // None of these takes one: it's read so that it can be reported, with its body.
      takesWith: rest == .words && !opensBody && !takesThen, bodyIsRaw: bodyIsRaw)
  }
}

extension SlotDeclaration {
  /// An option of a language keyword.
  static func option(
    _ name: String, _ schema: Schema = .text, repeats: Bool = false, required: Bool = false
  ) -> SlotDeclaration {
    SlotDeclaration(
      role: .option, name: name, schema: repeats ? .list(of: schema) : schema,
      required: required, repeats: repeats)
  }

  /// An argument of a language keyword.
  static func argument(
    _ name: String, _ schema: Schema = .text, required: Bool = true, variadic: Bool = false
  ) -> SlotDeclaration {
    SlotDeclaration(
      role: .argument, name: name, schema: variadic ? .list(of: schema) : schema,
      required: required && !variadic, variadic: variadic)
  }

  /// A kind, and the options beside it (docs/wrapp/types.md § "Kinds").
  static let kindOptions: [SlotDeclaration] = [
    .option("kind"), .option("of"), .option("one-of", .any), .option("pattern", .text(.regex)),
    .option("min", .number), .option("max", .number),
  ]
}

/// The words of a line that aren't options.
func plainWords(_ rest: [String]) -> [String] { rest.filter { !$0.hasPrefix("--") } }

/// Whether a line's words give an option of a name.
func gives(_ option: String, _ rest: [String]) -> Bool {
  rest.contains { $0 == "--" + option || $0.hasPrefix("--\(option)=") }
}
