import Testing
import WrappaSyntax

/// @see docs/wrapp/syntax.md § "Names and `AS`"
@Suite struct NameTests {
  @Test func asFollowedByANameEndingTheLineIsTheName() throws {
    let parsed = try node("USE wine AS w   # short")
    #expect(words(parsed) == ["wine"])
    #expect(parsed.asName?.text == "w")
    #expect(parsed.asName?.location == location(1, 13))
    #expect(parsed.comment == "# short")
  }

  @Test func asIsCaseInsensitive() throws {
    #expect(try node("MOUNT a as m").asName?.text == "m")
  }

  @Test func aLineMayHaveOnlyAName() throws {
    let parsed = try node("CALM::STILL-SIGNAL --still-for=10s AS installer-still")
    #expect(parsed.items.count == 1)
    #expect(parsed.asName?.text == "installer-still")
  }

  @Test func asElsewhereIsAnOrdinaryWord() throws {
    let parsed = try node("ADD as a b")
    #expect(parsed.asName == nil)
    #expect(words(parsed) == ["as", "a", "b"])
  }

  @Test func aQuotedAsIsAnOrdinaryWord() throws {
    let parsed = try node(#"ADD a "AS" b"#)
    #expect(parsed.asName == nil)
    #expect(words(parsed) == ["a", "AS", "b"])
  }

  @Test func asFollowedByMoreThanOneWordIsOrdinary() throws {
    #expect(try node("ADD a AS b c").asName == nil)
  }

  @Test func aNameIsNamesJoinedByDoubleColons() throws {
    #expect(try node("USE a AS wine::helper").asName?.text == "wine::helper")
    #expect(try node("USE a AS b:c").asName == nil)
    #expect(try node("USE a AS b::").asName == nil)
    #expect(try node("USE a AS ::b").asName == nil)
  }

  @Test func anAssignmentMayEndWithAName() throws {
    let parsed = try node("STATE x = {a: 1} AS y")
    #expect(parsed.assignment?.text == "{a: 1}")
    #expect(parsed.asName?.text == "y")
  }

  @Test func anAsInsideAnExpressionsBracketsIsntAName() throws {
    let parsed = try node("CONST x = [a AS b]")
    #expect(parsed.assignment?.text == "[a AS b]")
    #expect(parsed.asName == nil)
  }
}

/// @see docs/wrapp/syntax.md § "What a signature tells the parser"
@Suite struct ShapeTests {
  @Test func anUnknownKeywordIsReadAsWordsWithNoBodyAndNoProblem() throws {
    let tree = parse("FROBNICATE a --b c\nADD d")
    #expect(tree.problems == [])
    #expect(tree.nodes.map(\.keyword) == ["FROBNICATE", "ADD"])
    #expect(try #require(tree.nodes[safe: 0]).body == nil)
  }

  @Test func theKeywordMayBeSeveralWords() throws {
    let parsed = try node("REGISTER INSTRUCTION frob ./frob")
    #expect(parsed.keyword == "REGISTER INSTRUCTION")
    #expect(words(parsed) == ["frob", "./frob"])
  }

  @Test func theLookupGetsTheLinesWords() throws {
    struct Recording: SignatureLookup {
      func shape(of words: [String], in context: [String]) -> LineShape? {
        #expect(words == ["ADD", "--x=[1, 2]", "\"a b\"", "=", "c"])
        return nil
      }
    }
    _ = Parser.parse(#"ADD --x=[1, 2] "a b" = c # note"#, file: "f", signatures: Recording())
  }

  @Test func aLineOpensABodyOnlyInTheFormItsSignatureSays() throws {
    let tree = parse("LAUNCH ./game\nLAUNCH\n  RUN a\nEND")
    #expect(tree.problems == [])
    #expect(tree.nodes.count == 2)
    #expect(try #require(tree.nodes[safe: 0]).body == nil)
    #expect(try #require(tree.nodes[safe: 1]).body?.count == 1)
  }

  /// @see docs/wrapp/syntax.md § "Case"
  @Test func keywordsAreKeptAsWritten() throws {
    let tree = parse("stage a\n  run make\nend")
    #expect(tree.problems == [])
    #expect(try #require(tree.nodes[safe: 0]).keyword == "stage")
    #expect(try #require(tree.nodes[safe: 0]).body?.first.map(rawText) == "make")
  }
}
