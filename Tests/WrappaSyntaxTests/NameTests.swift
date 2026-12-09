import Testing
import WrappaSyntax

/// @see docs/wrappfile/syntax.md § "Names and `AS`"
@Suite struct NameTests {
  @Test func asFollowedByANameEndingTheLineIsTheName() {
    let parsed = node("USE wine AS w   # short")
    #expect(words(parsed) == ["wine"])
    #expect(parsed.asName?.text == "w")
    #expect(parsed.asName?.location == location(1, 13))
    #expect(parsed.comment == "# short")
  }

  @Test func asIsCaseInsensitive() {
    #expect(node("MOUNT a as m").asName?.text == "m")
  }

  @Test func aLineMayHaveOnlyAName() {
    let parsed = node("WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy")
    #expect(parsed.items.count == 1)
    #expect(parsed.asName?.text == "installer-busy")
  }

  @Test func asElsewhereIsAnOrdinaryWord() {
    let parsed = node("ADD as a b")
    #expect(parsed.asName == nil)
    #expect(words(parsed) == ["as", "a", "b"])
  }

  @Test func aQuotedAsIsAnOrdinaryWord() {
    let parsed = node(#"ADD a "AS" b"#)
    #expect(parsed.asName == nil)
    #expect(words(parsed) == ["a", "AS", "b"])
  }

  @Test func asFollowedByMoreThanOneWordIsOrdinary() {
    #expect(node("ADD a AS b c").asName == nil)
  }

  @Test func aNameIsNamesJoinedByDoubleColons() {
    #expect(node("USE a AS wine::helper").asName?.text == "wine::helper")
    #expect(node("USE a AS b:c").asName == nil)
    #expect(node("USE a AS b::").asName == nil)
    #expect(node("USE a AS ::b").asName == nil)
  }

  @Test func anAssignmentMayEndWithAName() {
    let parsed = node("STATE x = {a: 1} AS y")
    #expect(parsed.assignment?.text == "{a: 1}")
    #expect(parsed.asName?.text == "y")
  }

  @Test func anAsInsideAnExpressionsBracketsIsntAName() {
    let parsed = node("CONST x = [a AS b]")
    #expect(parsed.assignment?.text == "[a AS b]")
    #expect(parsed.asName == nil)
  }
}

/// @see docs/wrappfile/syntax.md § "What a signature tells the parser"
@Suite struct ShapeTests {
  @Test func anUnknownKeywordIsReadAsWordsWithNoBodyAndNoProblem() {
    let tree = parse("FROBNICATE a --b c\nADD d")
    #expect(tree.problems == [])
    #expect(tree.nodes.map(\.keyword) == ["FROBNICATE", "ADD"])
    #expect(tree.nodes[0].body == nil)
  }

  @Test func theKeywordMayBeSeveralWords() {
    let parsed = node("REGISTER INSTRUCTION frob ./frob")
    #expect(parsed.keyword == "REGISTER INSTRUCTION")
    #expect(words(parsed) == ["frob", "./frob"])
  }

  @Test func theLookupGetsTheLinesWords() {
    struct Recording: SignatureLookup {
      func shape(of words: [String], in context: [String]) -> LineShape? {
        #expect(words == ["ADD", "--x=[1, 2]", "\"a b\"", "=", "c"])
        return nil
      }
    }
    _ = Parser.parse(#"ADD --x=[1, 2] "a b" = c # note"#, file: "f", signatures: Recording())
  }

  @Test func aLineOpensABodyOnlyInTheFormItsSignatureSays() {
    let tree = parse("LAUNCH ./game\nLAUNCH\n  RUN a\nEND")
    #expect(tree.problems == [])
    #expect(tree.nodes.count == 2)
    #expect(tree.nodes[0].body == nil)
    #expect(tree.nodes[1].body?.count == 1)
  }

  /// @see docs/wrappfile/syntax.md § "Case"
  @Test func keywordsAreKeptAsWritten() {
    let tree = parse("stage a\n  run make\nend")
    #expect(tree.problems == [])
    #expect(tree.nodes[0].keyword == "stage")
    #expect(tree.nodes[0].body?.first.map(rawText) == "make")
  }
}
