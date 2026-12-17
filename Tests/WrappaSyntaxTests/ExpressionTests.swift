import Testing
import WrappaSyntax

/// @see docs/wrapp/syntax.md § "After `=`"
@Suite struct AssignmentTests {
  @Test func aLoneEqualsStartsAnExpressionToTheLinesEnd() throws {
    let parsed = try node("STATE foo --kind=object = {bar: 4}   # comment")
    #expect(words(parsed) == ["foo"])
    #expect(options(parsed).map(\.name) == ["kind"])
    #expect(parsed.assignment == Expression(text: "{bar: 4}", location: location(1, 27)))
    #expect(parsed.comment == "# comment")
  }

  @Test func anExpressionNeedsNoValueBraces() throws {
    let parsed = try node("SET attempt = state.attempt + 1")
    #expect(parsed.assignment?.text == "state.attempt + 1")
  }

  @Test func anEqualsWithoutSpacesIsPartOfAWord() throws {
    let parsed = try node("STATE foo={bar: 4}")
    #expect(parsed.assignment == nil)
    #expect(words(parsed) == ["foo={bar:", "4}"])
  }

  @Test func anExpressionContinuesWhileABracketIsOpen() throws {
    let text = """
      CONST patches = {
        taffy-sort: {url: "https://example.com/taffy.zip"},  # the first
        widescreen: {url: "https://example.com/wide.zip"},
      }
      ADD a
      """
    let tree = parse(text)
    #expect(tree.problems == [])
    #expect(tree.nodes.map(\.keyword) == ["CONST", "ADD"])
    #expect(
      try #require(tree.nodes[safe: 0]).assignment?.text == """
        {
          taffy-sort: {url: "https://example.com/taffy.zip"},
          widescreen: {url: "https://example.com/wide.zip"},
        }
        """)
    #expect(try #require(tree.nodes[safe: 0]).lineRange == 1...4)
  }

  @Test func quotesInAnExpressionKeepBracketsAndHashes() throws {
    let parsed = try node(#"CONST x = "{ # [" + "a ""b"" c""#)
    #expect(parsed.assignment?.text == #""{ # [" + "a ""b"" c""#)
    #expect(parsed.comment == nil)
  }

  @Test func aLoneBackslashContinuesAnExpression() throws {
    let parsed = try node("SET n = state.total \\\n  - state.done")
    #expect(parsed.assignment?.text == "state.total - state.done")
  }

  @Test func anUnclosedBracketIsReportedAtItsOpening() throws {
    let tree = parse("CONST x = {a: [1,\n  2")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket"])
    #expect(tree.problems[0].location == location(1, 15))
  }

  @Test func anUnclosedBracketStopsAtALineThatStartsANode() throws {
    let tree = parse("STAGE s\n  CONST x = {a: 1\n  ADD b\n  CONST y = [1,\n    ADD c\nEND\nADD d")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket", "unclosed-bracket"])
    #expect(tree.problems.map(\.location) == [location(2, 13), location(4, 13)])
    #expect(tree.problems[0].message.contains("line 3"))
    let stage = try #require(tree.nodes[safe: 0])
    #expect(stage.body?.map(\.keyword) == ["CONST", "ADD", "CONST"])
    #expect(stage.body?[0].assignment?.text == "{a: 1")
    #expect(stage.body?[2].assignment?.text == "[1,\n    ADD c")
    #expect(stage.endLocation == location(6, 1))
    #expect(tree.nodes.map(\.keyword) == ["STAGE", "ADD"])
  }

  @Test func anOptionsUnclosedBracketStopsTheSameWay() throws {
    let tree = parse("ADD --x=[1\nADD b")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket"])
    #expect(tree.nodes.count == 2)
  }

  @Test func anUnclosedQuoteIsReported() throws {
    let tree = parse("CONST x = \"abc\nADD a")
    #expect(tree.problems.map(\.check) == ["unclosed-quote"])
    #expect(tree.problems[0].location == location(1, 11))
    #expect(tree.nodes.count == 2)
  }

  @Test func anEmptyAssignmentIsStillOne() throws {
    let parsed = try node("CONST x =")
    #expect(parsed.assignment?.text == "")
  }
}

/// @see docs/wrapp/syntax.md § "What a signature tells the parser" - an expression rest
@Suite struct ExpressionRestTests {
  @Test func theRestIsAnExpression() throws {
    let tree = parse("IF \"a\" IN {a: 1}\nEND")
    #expect(tree.problems == [])
    #expect(
      try #require(tree.nodes[safe: 0]).expression
        == Expression(text: "\"a\" IN {a: 1}", location: location(1, 4)))
    #expect(try #require(tree.nodes[safe: 0]).items.isEmpty)
  }

  @Test func anExpressionRestContinuesWhileABracketIsOpen() throws {
    let tree = parse("IF state.x IN [\n  1, 2]\n  ADD a\nEND")
    #expect(tree.problems == [])
    #expect(try #require(tree.nodes[safe: 0]).expression?.text == "state.x IN [\n  1, 2]")
    #expect(try #require(tree.nodes[safe: 0]).body?.map(\.keyword) == ["ADD"])
  }

  @Test func aCommentEndsAnExpressionRest() throws {
    let tree = parse("IF platform.arch == \"arm64\"  # Apple silicon\nEND")
    #expect(try #require(tree.nodes[safe: 0]).expression?.text == "platform.arch == \"arm64\"")
    #expect(try #require(tree.nodes[safe: 0]).comment == "# Apple silicon")
  }

  @Test func optionsMayComeBeforeAnExpressionRest() throws {
    let tree = parse("IF --strict a == b\nEND")
    #expect(options(try #require(tree.nodes[safe: 0])).map(\.name) == ["strict"])
    #expect(try #require(tree.nodes[safe: 0]).expression?.text == "a == b")
  }
}
