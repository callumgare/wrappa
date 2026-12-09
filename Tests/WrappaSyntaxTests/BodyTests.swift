import Testing
import WrappaSyntax

/// @see docs/wrappfile/blocks-and-scope.md § "Ending a block"
@Suite struct BodyTests {
  @Test func aBodyHoldsTheLinesUpToItsEnd() {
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
    let stage = tree.nodes[0]
    #expect(words(stage) == ["game", "FROM", "base"])
    #expect(stage.body?.map(\.keyword) == ["ADD", "RUN"])
    #expect(stage.endLocation == location(4, 1))
    #expect(stage.lineRange == 1...1)
  }

  @Test func endClosesTheInnermostBody() {
    let tree = parse("STAGE a\n  REPEAT\n    ADD x\n  UNTIL done\n  STAGE b\n  end\nEnd")
    #expect(tree.problems == [])
    let outer = tree.nodes[0]
    #expect(outer.body?.map(\.keyword) == ["REPEAT", "STAGE"])
    #expect(outer.endLocation == location(7, 1))
    #expect(outer.body?[1].endLocation == location(6, 3))
  }

  @Test func elseIfAndElseOpenTheNextBranch() {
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
    let ifNode = tree.nodes[0]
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

  @Test func untilClosesARepeat() {
    let tree = parse("REPEAT\n  ADD x\nUNTIL state.done\nADD y")
    #expect(tree.problems == [])
    let repeatNode = tree.nodes[0]
    #expect(repeatNode.body?.count == 1)
    #expect(repeatNode.branches.map(\.keyword) == ["UNTIL"])
    #expect(repeatNode.branches[0].expression?.text == "state.done")
    #expect(repeatNode.branches[0].body.isEmpty)
    #expect(repeatNode.endLocation == location(3, 1))
    #expect(tree.nodes.count == 2)
  }

  @Test func aClosingLineOnlyClosesTheInnermostBody() {
    let tree = parse("IF a\n  STAGE s\n    UNTIL x\n  END\nEND")
    #expect(tree.problems == [])
    let stage = tree.nodes[0].body?[0]
    #expect(stage?.body?.map(\.keyword) == ["UNTIL"])
    #expect(tree.nodes[0].branches.isEmpty)
  }

  @Test func aBodyLeftOpenIsAnErrorNamingItsLine() {
    let tree = parse("STAGE a\n  IF b\n    ADD c\n")
    #expect(tree.problems.map(\.check) == ["unclosed-body", "unclosed-body"])
    #expect(tree.problems.map(\.location) == [location(1, 1), location(2, 3)])
    #expect(tree.problems[1].message.contains("line 2"))
    #expect(tree.nodes[0].body?[0].body?.count == 1)
    #expect(tree.nodes[0].endLocation == nil)
  }

  @Test func aStrayEndIsAnError() {
    let tree = parse("ADD a\nEND\nADD b")
    #expect(tree.problems.map(\.check) == ["unexpected-end"])
    #expect(tree.problems[0].location == location(2, 1))
    #expect(tree.nodes.count == 2)
  }

  @Test func endTakesNothingAfterIt() {
    let tree = parse("STAGE a\nEND a")
    #expect(tree.problems.map(\.check) == ["words-after-end"])
    #expect(tree.nodes[0].endLocation == location(2, 1))
  }

  @Test func endMayHaveAComment() {
    #expect(parse("STAGE a\nEND # done").problems == [])
  }
}

/// @see docs/implementation-notes.md § "The parser and the planner" - recovery and a lossless tree
@Suite struct TreeTests {
  @Test func severalProblemsAreReportedInOrder() {
    let tree = parse("ADD \"a\nEND\nADD $x\nSTAGE s\n  ADD ${b\n")
    #expect(
      tree.problems.map(\.check) == [
        "unclosed-quote", "unexpected-end", "bad-dollar", "unclosed-body", "unclosed-bracket",
      ])
  }

  @Test func theLinesGiveBackTheFile() {
    let text = "STAGE a  # c\r\n\tRUN x \\\n  y\n\n# end\nEND\n"
    let tree = parse(text)
    #expect(tree.lines.joined(separator: "\n") == text)
    #expect(tree.problems == [])
    #expect(tree.nodes[0].comment == "# c")
    #expect(rawText(tree.nodes[0].body![0]) == "x y")
  }

  @Test func locationsAreOneBasedLinesAndColumns() {
    let tree = parse("\n  ADD  a")
    #expect(tree.nodes[0].location == location(2, 3))
    guard case .word(let word) = tree.nodes[0].items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(word.location == location(2, 8))
    #expect(tree.file == "Wrappfile")
  }
}
