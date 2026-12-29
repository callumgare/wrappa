import Testing
import WrappaSyntax

/// @see docs/wrapp/syntax.md § "Lines"
@Suite struct BodyTests {
  @Test func aBodyHoldsTheLinesUpToItsEnd() throws {
    let text = """
      STAGE game FROM base
        ADD a
        RUN make
      END   # the stage
      ADD b
      """
    let tree = parse(text)
    #expect(tree.problems == [])
    #expect(tree.nodes.map(\.keyword) == ["STAGE", "ADD"])
    let stage = try #require(tree.nodes[safe: 0])
    #expect(words(stage) == ["game", "FROM", "base"])
    #expect(stage.body?.map(\.keyword) == ["ADD", "RUN"])
    #expect(stage.endLocation == location(4, 1))
    #expect(stage.lineRange == 1...1)
  }

  @Test func endClosesTheInnermostBody() throws {
    let tree = parse("STAGE a\n  REPEAT\n    ADD x\n  UNTIL done\n  STAGE b\n  end\nEnd")
    #expect(tree.problems == [])
    let outer = try #require(tree.nodes[safe: 0])
    #expect(outer.body?.map(\.keyword) == ["REPEAT", "STAGE"])
    #expect(outer.endLocation == location(7, 1))
    #expect(outer.body?[1].endLocation == location(6, 3))
  }

  @Test func elseIfAndElseOpenTheNextBranch() throws {
    let text = """
      IF a
        ADD one
      ELSE IF b == {x: 1}   # second
        ADD two
      else
        ADD three
        ADD four
      END
      """
    let tree = parse(text)
    #expect(tree.problems == [])
    let ifNode = try #require(tree.nodes[safe: 0])
    #expect(ifNode.expression?.text == "a")
    #expect(ifNode.body.map { $0.flatMap(words) } == ["one"])
    #expect(ifNode.branches.map(\.keyword) == ["ELSE IF", "else"])
    #expect(ifNode.branches[0].expression?.text == "b == {x: 1}")
    #expect(ifNode.branches[0].comment == "# second")
    #expect(ifNode.branches[0].body.flatMap(words) == ["two"])
    #expect(ifNode.branches[1].expression == nil)
    #expect(ifNode.branches[1].body.flatMap(words) == ["three", "four"])
    #expect(ifNode.branches[1].location == location(5, 1))
    #expect(ifNode.endLocation == location(8, 1))
  }

  @Test func untilClosesARepeat() throws {
    let tree = parse("REPEAT\n  ADD x\nUNTIL var.done\nADD y")
    #expect(tree.problems == [])
    let repeatNode = try #require(tree.nodes[safe: 0])
    #expect(repeatNode.body?.count == 1)
    #expect(repeatNode.branches.map(\.keyword) == ["UNTIL"])
    #expect(repeatNode.branches[0].expression?.text == "var.done")
    #expect(repeatNode.branches[0].body.isEmpty)
    #expect(repeatNode.endLocation == location(3, 1))
    #expect(tree.nodes.count == 2)
  }

  @Test func aClosingLineOfAnOuterBodyClosesTheBodiesInsideIt() throws {
    let tree = parse("IF a\n  STAGE s\n    ADD x\nELSE\n  ADD y\nEND")
    #expect(tree.problems.map(\.check) == ["unclosed-body"])
    #expect(tree.problems[0].location == location(2, 3))
    #expect(tree.problems[0].message.contains("line 4"))
    let ifNode = try #require(tree.nodes[safe: 0])
    #expect(ifNode.body?.map(\.keyword) == ["STAGE"])
    #expect(ifNode.body?[0].body?.map(\.keyword) == ["ADD"])
    #expect(ifNode.branches.map(\.keyword) == ["ELSE"])
    #expect(ifNode.branches[0].body.map(\.keyword) == ["ADD"])
    #expect(ifNode.endLocation == location(6, 1))
  }

  @Test func aClosingLineNoOpenBodyTakesClosesNothing() throws {
    let tree = parse("STAGE s\n  ELSE\n  ADD a\nEND\nUNTIL x")
    #expect(tree.problems.map(\.check) == ["unexpected-end", "unexpected-end"])
    #expect(tree.problems.map(\.location) == [location(2, 3), location(5, 1)])
    #expect(tree.nodes.count == 1)
    #expect(try #require(tree.nodes[safe: 0]).body?.map(\.keyword) == ["ADD"])
    #expect(try #require(tree.nodes[safe: 0]).endLocation == location(4, 1))
  }

  @Test func aClosingLinesShapeComesFromItsBodysSignature() throws {
    let tree = parse("IF a\nELSE IF b == [\n  1]\nEND")
    #expect(tree.problems == [])
    #expect(try #require(tree.nodes[safe: 0]).branches[0].expression?.text == "b == [\n  1]")
    #expect(try #require(tree.nodes[safe: 0]).branches[0].lineRange == 2...3)
  }

  @Test func aClosingLineTakesNoAssignmentOrName() throws {
    let tree = parse("IF a\nELSE x AS y\nEND\nREPEAT\nUNTIL b = c")
    #expect(tree.problems.map(\.check) == ["words-after-closing"])
    #expect(tree.problems[0].location == location(2, 1))
    #expect(tree.nodes.count == 2)
  }

  /// @see docs/check-ids.md § "`words-after-closing`" - anything but a comment after ELSE
  @Test func elseTakesNothingAfterIt() throws {
    let tree = parse("IF a\nELSE LAUNCH /usr/bin/false\nEND\nTRY\nELSE # a comment\nEND")
    #expect(tree.problems.map(\.check) == ["words-after-closing"])
    #expect(tree.problems[0].location == location(2, 1))
  }

  @Test func aRepeatIsClosedOnlyByUntil() throws {
    let tree = parse("REPEAT\n  ADD a\nEND\nADD b")
    #expect(tree.problems.map(\.check) == ["missing-until"])
    #expect(tree.problems[0].location == location(3, 1))
    #expect(tree.problems[0].message.contains("UNTIL"))
    #expect(tree.nodes.map(\.keyword) == ["REPEAT", "ADD"])
  }

  @Test func anUnclosedRepeatSaysToEndItWithUntil() throws {
    let tree = parse("REPEAT\n  ADD a")
    #expect(tree.problems.map(\.check) == ["unclosed-body"])
    #expect(tree.problems[0].message.contains("UNTIL"))
  }

  @Test func aBodyLeftOpenIsAnErrorNamingItsLine() throws {
    let tree = parse("STAGE a\n  IF b\n    ADD c\n")
    #expect(tree.problems.map(\.check) == ["unclosed-body", "unclosed-body"])
    #expect(tree.problems.map(\.location) == [location(1, 1), location(2, 3)])
    #expect(tree.problems[1].message.contains("line 2"))
    #expect(try #require(tree.nodes[safe: 0]).body?[0].body?.count == 1)
    #expect(try #require(tree.nodes[safe: 0]).endLocation == nil)
  }

  @Test func aStrayEndIsAnError() throws {
    let tree = parse("ADD a\nEND\nADD b")
    #expect(tree.problems.map(\.check) == ["unexpected-end"])
    #expect(tree.problems[0].location == location(2, 1))
    #expect(tree.nodes.count == 2)
  }

  @Test func endTakesNothingAfterIt() throws {
    let tree = parse("STAGE a\nEND a")
    #expect(tree.problems.map(\.check) == ["words-after-end"])
    #expect(try #require(tree.nodes[safe: 0]).endLocation == location(2, 1))
  }

  @Test func endMayHaveAComment() throws {
    #expect(parse("STAGE a\nEND # done").problems == [])
  }
}

/// @see docs/wrapp/syntax.md § "`THEN`: a body of one statement"
@Suite struct ThenTests {
  @Test func theStatementAfterItIsTheBody() throws {
    let tree = parse("ON a b THEN ADD c --d\nADD e")
    #expect(tree.problems == [])
    #expect(tree.nodes.map(\.keyword) == ["ON", "ADD"])
    let on = try #require(tree.nodes[safe: 0])
    #expect(words(on) == ["a", "b"])
    #expect(on.thenKeyword == location(1, 8))
    #expect(on.endLocation == nil)
    let inner = try #require(on.body?[safe: 0])
    #expect(on.body?.count == 1)
    #expect(inner.location == location(1, 13))
    #expect(words(inner) == ["c"])
    #expect(options(inner).map(\.name) == ["d"])
  }

  @Test func itsStatementKeepsItsAsItsCommandAndItsComment() throws {
    let named = try node("ON a THEN RUN --detach sleep 5 AS s")
    #expect(named.asName == nil)
    #expect(named.body?.first?.asName?.literal == "s")
    let raw = try node("ON a then RUN echo THEN \"x y\"")
    #expect(raw.body?.first.flatMap(rawText) == "echo THEN \"x y\"")
    let commented = try node("ON a THEN ADD b  # why")
    #expect(commented.comment == nil)
    #expect(commented.body?.first?.comment == "# why")
  }

  @Test func aLineContinuesOnEitherSideOfIt() throws {
    let before = try node("ON a \\\n    THEN ADD b")
    #expect(before.thenKeyword == location(2, 5))
    #expect(before.lineRange == 1...2)
    let after = try node("ON a THEN \\\n    ADD b \\\n    c")
    #expect(after.body?.first?.location == location(2, 5))
    #expect(after.lineRange == 1...3)
    #expect(after.body?.first.map(words) == ["b", "c"])
  }

  @Test func anExpressionEndsAtIt() throws {
    let on = try node("ON CONDITION [a, THEN] == \"THEN\" THEN ADD b")
    #expect(on.expression?.text == "[a, THEN] == \"THEN\"")
    #expect(on.body?.map(\.keyword) == ["ADD"])
  }

  /// § "`THEN`: a body of one statement" - quoted, or on another keyword, it's an
  /// ordinary word.
  @Test func anywhereElseItsAWord() throws {
    #expect(words(try node("ADD a THEN b")) == ["a", "THEN", "b"])
    let quoted = parse("ON a \"THEN\"\n  ADD b\nEND")
    #expect(quoted.problems == [])
    #expect(quoted.nodes.first.map(words) == ["a", "THEN"])
    let signal = parse("SIGNAL s\n  ON a THEN b\nEND")
    #expect(signal.problems == [])
    #expect(signal.nodes.first?.body?.first.map(words) == ["a", "THEN", "b"])
  }

  @Test func nothingAfterItIsAnError() {
    #expect(checks("ON a THEN\nADD b") == ["then-without-statement"])
    #expect(checks("ON a THEN  # why\nADD b") == ["then-without-statement"])
    #expect(checks("ON a THEN END") == ["then-without-statement"])
  }

  /// A block after it is still read to its own `END`, so what follows isn't misread.
  @Test func aBlockAfterItIsAnErrorAndItsEndClosesIt() throws {
    let tree = parse("STAGE s\n  ON a THEN IF b\n    ADD c\n  ELSE\n    ADD d\n  END\n  ADD e\nEND")
    #expect(tree.problems.map(\.check) == ["then-opens-block"])
    let stage = try #require(tree.nodes[safe: 0])
    #expect(stage.body?.map(\.keyword) == ["ON", "ADD"])
    #expect(stage.body?[safe: 0]?.body?.map(\.keyword) == ["IF"])
  }

  @Test func aBlockAfterSeveralIsReportedOnce() throws {
    let tree = parse("ON a THEN ON b THEN IF c\n  ADD d\nEND\nADD e")
    #expect(tree.problems.map(\.check) == ["then-opens-block"])
    #expect(tree.nodes.map(\.keyword) == ["ON", "ADD"])
  }

  @Test func anOnAfterItMayHaveOneToo() throws {
    let on = try node("ON a THEN ON b THEN ADD c")
    #expect(on.body?.first?.thenKeyword == location(1, 16))
    #expect(on.body?.first?.body?.map(\.keyword) == ["ADD"])
  }
}

/// @see docs/wrapp/syntax.md § "What a signature tells the parser" - whether the line opens a body, in each context
@Suite struct ContextTests {
  @Test func theLookupIsGivenTheEnclosingKeywords() throws {
    let tree = parse("STAGE s\n  ON x\n    ADD a\n  END\n  SIGNAL t\n    ON y\n  END\nEND")
    #expect(tree.problems == [])
    let stage = try #require(tree.nodes[safe: 0])
    #expect(stage.body?.map(\.keyword) == ["ON", "SIGNAL"])
    #expect(stage.body?[0].body?.count == 1)
    #expect(stage.body?[1].body?.map(\.keyword) == ["ON"])
    #expect(stage.body?[1].body?[0].body == nil)
  }

  @Test func theContextIsOutermostFirstAndUpperCased() throws {
    final class Recording: SignatureLookup, @unchecked Sendable {
      var contexts: [[String]] = []
      func shape(of words: [String], in context: [String]) -> LineShape? {
        contexts.append(context)
        return LineShape(opensBody: words[0].lowercased() != "add")
      }
    }
    let lookup = Recording()
    _ = Parser.parse("stage a\n  register instruction x\n    add b", file: "f", signatures: lookup)
    #expect(lookup.contexts == [[], ["STAGE"], ["STAGE", "REGISTER"]])
  }
}

/// @see docs/architecture.md § "The parser and the planner" - recovery and a lossless tree
@Suite struct TreeTests {
  @Test func severalProblemsAreReportedInOrder() throws {
    let tree = parse("ADD \"a\nEND\nADD $x\nSTAGE s\n  ADD ${b\n")
    #expect(
      tree.problems.map(\.check) == [
        "unclosed-quote", "unexpected-end", "bad-dollar", "unclosed-body", "unclosed-bracket",
      ])
  }

  @Test func theLinesGiveBackTheFile() throws {
    let text = "STAGE a  # c\r\n\tRUN x \\\n  y\n\n# end\nEND\n"
    let tree = parse(text)
    #expect(tree.lines.joined(separator: "\n") == text)
    #expect(tree.problems == [])
    #expect(try #require(tree.nodes[safe: 0]).comment == "# c")
    #expect(rawText(try #require(tree.nodes[safe: 0]).body![0]) == "x y")
  }

  @Test func locationsAreOneBasedLinesAndColumns() throws {
    let tree = parse("\n  ADD  a")
    #expect(try #require(tree.nodes[safe: 0]).location == location(2, 3))
    guard case .word(let word) = try #require(tree.nodes[safe: 0]).items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(word.location == location(2, 8))
    #expect(tree.file == "app.wap")
  }
}
