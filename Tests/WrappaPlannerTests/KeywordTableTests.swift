import Foundation
import Testing
import WrappaSyntax
import WrappaTestSupport

@testable import WrappaPlanner

/// The shape a line has, written in a context of enclosing keywords.
private func shape(_ line: String, in context: [String] = []) -> LineShape? {
  Signatures().shape(of: line.split(separator: " ").map(String.init), in: context)
}

/// The keyword table holds every keyword the spec has.
@Suite struct KeywordTableTests {
  /// The instructions docs/wrappfile/instructions.md's table lists, by name.
  static func documentedInstructions() throws -> [String] {
    let text = try String(
      contentsOf: Repo.docs.appending(path: "wrappfile/instructions.md"), encoding: .utf8)
    return text.split(separator: "\n").compactMap { line in
      guard line.hasPrefix("| [`") else { return nil }
      return line.dropFirst(4).prefix { $0 != "`" }.description
    }
  }

  /// @see docs/wrappfile/instructions.md § "Instructions"
  @Test func everyInstructionIsInTheTable() throws {
    let documented = try Self.documentedInstructions()
    #expect(documented.count >= 30)
    for name in documented {
      // REGISTER is a keyword with each extension point (everyExtensionPointIsAKeyword).
      let words = name == "REGISTER" ? [name, "INSTRUCTION"] : [name]
      #expect(KeywordTable.keyword(startingWith: words) != nil, "\(name) isn't in the table")
    }
  }

  /// @see docs/wrappfile/instructions.md § "Nodes of other contexts"
  @Test func theNodesOfOtherContextsAreInTheTable() {
    #expect(KeywordTable.keyword(startingWith: ["PARAM"])?.name == "PARAM")
    #expect(KeywordTable.keyword(startingWith: ["FIELD"])?.name == "FIELD")
  }

  /// @see docs/extensions/extension-points.md § "REGISTER" - `<extension point>` is a keyword
  @Test(arguments: [
    "INSTRUCTION", "UNPACKER", "PATH-SCHEME", "EDITOR", "COMMAND-RUNNER", "MOUNT-TYPE", "TOOL",
    "WATCHABLE", "KIND",
  ])
  func everyExtensionPointIsAKeyword(point: String) {
    #expect(KeywordTable.keyword(startingWith: ["REGISTER", point])?.name == "REGISTER \(point)")
  }

  /// @see docs/wrappfile/instructions.md § "ON"
  @Test func onTakesItsLongestKeyword() {
    #expect(
      KeywordTable.keyword(startingWith: ["on", "state", "change", "x"])?.name == "ON STATE CHANGE")
    #expect(KeywordTable.keyword(startingWith: ["ON", "BUILD", "END"])?.name == "ON BUILD END")
    #expect(KeywordTable.keyword(startingWith: ["ON", "LOG", "x"])?.name == "ON")
  }
}

/// What the table tells the parser about each line.
///
/// @see docs/wrappfile/syntax.md § "What a signature tells the parser"
@Suite struct ShapeTests {
  @Test func onOpensABodyInAStageButNotAsASignalsWatcher() {
    #expect(shape("ON SIGNAL done", in: ["STAGE"])?.opensBody == true)
    #expect(shape("ON SIGNAL done", in: ["LAUNCH"])?.opensBody == true)
    #expect(shape("ON MANUAL TRIGGER", in: ["STAGE", "SIGNAL"])?.opensBody == false)
    #expect(shape("ON LOG x", in: ["REGISTER INSTRUCTION", "RETURN SIGNAL"])?.opensBody == false)
  }

  @Test func theFormIsTheLinesShape() {
    #expect(shape("LAUNCH")?.opensBody == true)
    #expect(shape("LAUNCH MacOS/tool")?.opensBody == false)
    #expect(shape("LAUNCH MacOS/tool")?.rest == .arguments)
    #expect(shape("SIGNAL progress")?.opensBody == true)
    #expect(shape("SIGNAL done ON MANUAL TRIGGER")?.opensBody == false)
    #expect(shape("RETURN SIGNAL")?.opensBody == true)
    #expect(shape("RETURN --kind=process server")?.opensBody == false)
  }

  /// @see docs/extensions/extension-points.md § "REGISTER" - one that ends with a path, or gives `--to`, is one line
  @Test func aRegisterOpensABlockOnlyWithoutAPathOrTo() {
    #expect(shape("REGISTER INSTRUCTION patch")?.opensBody == true)
    #expect(shape("REGISTER INSTRUCTION patch tools/patch")?.opensBody == false)
    #expect(shape("REGISTER UNPACKER --extension=.zst")?.opensBody == true)
    #expect(shape("REGISTER UNPACKER --extension=.zst tools/unzst")?.opensBody == false)
    #expect(shape("REGISTER PATH-SCHEME gog")?.opensBody == true)
    #expect(shape("REGISTER PATH-SCHEME gog --match=x --to=y")?.opensBody == false)
    #expect(shape("REGISTER COMMAND-RUNNER --match=^wine")?.opensBody == true)
    #expect(shape("REGISTER COMMAND-RUNNER --match=^wine --to=x")?.opensBody == false)
    #expect(shape("REGISTER EDITOR --option=registry tools/registry")?.opensBody == false)
    #expect(shape("REGISTER WATCHABLE PORT-OPEN tools/port-open")?.opensBody == false)
    #expect(shape("REGISTER KIND session")?.opensBody == true)
    #expect(shape("REGISTER INSTRUCTION patch")?.keywordWords == 2)
  }

  /// @see docs/wrappfile/blocks-and-scope.md § "Ending a block"
  @Test func closingLinesAreTheSignatures() {
    #expect(shape("IF x")?.closings.map(\.words) == [["ELSE", "IF"], ["ELSE"]])
    #expect(shape("TRY")?.closings.map(\.words) == [["ELSE"]])
    #expect(shape("REPEAT")?.closings.map(\.words) == [["UNTIL"]])
    #expect(shape("REPEAT")?.closedByEnd == false)
    #expect(Signatures().closingLine(["else", "if", "x"]) == ["ELSE", "IF"])
    #expect(Signatures().closingLine(["ELSE"]) == ["ELSE"])
    #expect(Signatures().closingLine(["UNTIL", "x"]) == ["UNTIL"])
    #expect(Signatures().closingLine(["END"]) == nil)
  }

  @Test func theRestIsWordsAnExpressionOrRaw() {
    #expect(shape("IF a == b")?.rest == .expression)
    #expect(shape("WHILE a")?.rest == .expression)
    #expect(shape("ON CONDITION a")?.rest == .expression)
    #expect(shape("FOR x IN y")?.rest == .expression)
    #expect(shape("FOR x IN y")?.wordsBeforeRest == 2)
    #expect(shape("RUN echo")?.rest == .raw)
    #expect(shape("START say hi")?.rawEndsAtAS == true)
    #expect(shape("RUN say hi")?.rawEndsAtAS == false)
    #expect(shape("STATE x = 1")?.rest == .words)
  }

  /// @see docs/wrappfile/syntax.md § "Case"
  @Test func keywordsAreCaseInsensitive() {
    #expect(shape("launch")?.opensBody == true)
    #expect(shape("on signal x", in: ["STAGE"])?.keywordWords == 2)
    #expect(shape("FROBNICATE x") == nil)
  }
}
