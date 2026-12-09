import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// The signatures the parser and the binder read: the core instructions', derived from
/// their declarations, and the language's own keywords, declared as data
/// (docs/implementation-notes.md § "Code instructions" - where signatures come from).
package struct Signatures: SignatureLookup {
  package init() {}

  /// The instruction that does work with a keyword, if one has it.
  package func instruction(_ keyword: String) -> (any WrappaInstruction.Type)? {
    CoreInstructions.named(keyword)
  }

  package func shape(of words: [String]) -> LineShape? {
    guard let first = words.first?.uppercased() else { return nil }
    if let instruction = instruction(first) {
      return LineShape(
        keywordWords: 1, opensBody: false,
        rest: instruction.signature.takesRawCommand ? .raw : .words, closings: [],
        rawEndsAtAS: false)
    }
    switch first {
    case "LAUNCH":
      // `LAUNCH` alone opens a block; `LAUNCH <program> …` is one line
      // (docs/wrappfile/syntax.md § "What a signature tells the parser").
      return LineShape(
        keywordWords: 1, opensBody: words.count == 1, rest: .words, closings: [],
        rawEndsAtAS: false)
    default:
      return nil
    }
  }
}
