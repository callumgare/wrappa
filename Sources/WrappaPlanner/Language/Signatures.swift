import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// The language's keywords: every keyword of docs/wrapp/instructions/, and the
/// nodes of other body contexts, declared as data (`Keyword`); the code instructions' come
/// from their declarations (docs/internals/handlers.md § "Two transports, one protocol").
package enum KeywordTable {
  package static let all: [Keyword] =
    [
      .const, .state, .set, .input, .store, .lock, .use, .signal, .launch, .param, .field,
      .returnHandle, .stage, .from, .ifBlock, .forLoop, .repeatLoop, .whileLoop, .tryBlock,
      .breakLoop,
      .layerHint, .onSignal, .onStateChange, .onCondition, .onManualTrigger, .onBuildEnd,
      .onWatcher, .fail, .ready, .registerInstruction, .registerUnpacker, .registerPathScheme,
      .registerEditor,
      .registerCommandRunner, .registerMountType, .registerTool, .registerWatchable,
      .registerKind,
    ] + CoreInstructions.all.map(Keyword.code)

  private static let byFirstWord: [String: [Keyword]] = Dictionary(
    grouping: all, by: { $0.words[0] }
  ).mapValues { $0.sorted { $0.words.count > $1.words.count } }

  /// The keyword a line's words start with, the longest that fits (`ON STATE CHANGE`
  /// before `ON`), compared case-insensitively.
  package static func keyword(startingWith words: [String]) -> Keyword? {
    let upper = words.map { $0.uppercased() }
    guard let first = upper.first else { return nil }
    return byFirstWord[first]?.first { keyword in
      keyword.words.count <= upper.count
        && Array(upper.prefix(keyword.words.count)) == keyword.words
    }
  }

  /// The closing lines a body's signature names besides `END`, longest first.
  static let closingLines: [[String]] = [["ELSE", "IF"], ["ELSE"], ["UNTIL"]]

  /// What the body of a node of a keyword, as the parser gives the context (its words
  /// upper-cased, joined by a space), is, inside a body of `outer`
  /// (docs/wrapp/blocks-and-scope.md § "Body contexts").
  package static func bodyContext(of keyword: String, in outer: BodyContext) -> BodyContext {
    var words = keyword.split(separator: " ").map(String.init)
    if words.first == "RETURN" {
      words = Array(words.dropFirst().drop { $0.hasPrefix("--") })
    }
    switch self.keyword(startingWith: words)?.body {
    case .context(let context)?: return context
    case .on?: return outer.on
    case .with?: return outer.isLaunch ? .launchWith : .buildWith
    case .plain?, .none?, nil: return outer
    }
  }

  /// The body context a line is in, from its enclosing nodes' keywords, outermost first.
  package static func context(_ enclosing: [String]) -> BodyContext {
    enclosing.reduce(.topLevel) { bodyContext(of: $1, in: $0) }
  }
}

/// The signatures the parser and the binder read: the keyword table's, by body context
/// (docs/wrapp/syntax.md § "What a signature tells the parser").
package struct Signatures: SignatureLookup {
  /// The custom instructions a file can use that are named like one of the language's
  /// keywords, in upper case: where that keyword isn't taken, such a line is a use of the
  /// custom one, one line of words (docs/wrapp/blocks-and-scope.md § "Body contexts").
  let custom: Set<String>

  package init(custom: Set<String> = []) { self.custom = custom }

  /// The custom instructions' names, of those given, that a keyword of the language has.
  static func sharingKeywords(_ names: some Sequence<String>) -> Set<String> {
    Set(names.filter { KeywordTable.keyword(startingWith: [$0])?.words == [$0] })
  }

  /// The instruction that does work with a keyword, if one has it.
  package func instruction(_ keyword: String) -> (any WrappaInstruction.Type)? {
    CoreInstructions.named(keyword)
  }

  package func shape(of words: [String], in context: [String]) -> LineShape? {
    if words.first?.uppercased() == "RETURN" {
      return returnShape(words, in: context)
    }
    guard let keyword = KeywordTable.keyword(startingWith: words) else { return nil }
    // docs/wrapp/blocks-and-scope.md § "Body contexts" - outside the contexts that take it, a
    // keyword's name is free for a custom instruction.
    if keyword.words.count == 1, custom.contains(keyword.name),
      !keyword.isTaken(
        in: KeywordTable.context(context), instructionBody: Self.inInstructionBody(context))
    {
      return LineShape(takesWith: true)
    }
    let rest = Array(words.dropFirst(keyword.words.count))
    var shape = keyword.form(for: rest).shape(keywordWords: keyword.words.count)
    // docs/wrapp/syntax.md § "What a signature tells the parser" - `ON` opens a body
    // in a stage or a launch, and none as a `SIGNAL`'s watcher.
    if keyword.words[0] == "ON" && KeywordTable.context(context) == .signal {
      shape.opensBody = false
      shape.takesThen = false
    }
    return shape
  }

  /// Whether the innermost `REGISTER` block around a line is a `REGISTER INSTRUCTION`'s,
  /// whose body may hold what a launch does too (docs/wrapp/blocks-and-scope.md
  /// § "Body contexts").
  static func inInstructionBody(_ context: [String]) -> Bool {
    let register = context.last { $0.uppercased().hasPrefix("REGISTER ") }
    return register?.uppercased().hasPrefix("REGISTER INSTRUCTION") ?? false
  }

  /// `RETURN [--kind=<kind>] <a node that makes one>` is read as the node it returns, its
  /// name left out (`RETURN SIGNAL` opens a signal's block); `RETURN [--kind=<kind>]
  /// <handle>` is words (docs/wrapp/instructions/return.md § "RETURN").
  func returnShape(_ words: [String], in context: [String]) -> LineShape {
    let options = words.dropFirst().prefix { $0.hasPrefix("--") }.count
    let node = Array(words.dropFirst(1 + options))
    guard let keyword = KeywordTable.keyword(startingWith: node),
      var shape = shape(of: Self.namedForm(of: keyword, node), in: context)
    else { return LineShape(takesWith: true) }
    shape.keywordWords += 1 + options
    return shape
  }

  /// A returned node's words with its name put back where the keyword names it first,
  /// so its form is found as written elsewhere.
  static func namedForm(of keyword: Keyword, _ words: [String]) -> [String] {
    guard keyword.namesFirst else { return words }
    return Array(words.prefix(keyword.words.count)) + ["_"] + words.dropFirst(keyword.words.count)
  }

  package func closingLine(_ words: [String]) -> [String]? {
    let upper = words.map { $0.uppercased() }
    return KeywordTable.closingLines.first { closing in
      closing.count <= upper.count && Array(upper.prefix(closing.count)) == closing
    }
  }
}
