import Testing
import WrappaSyntax

/// @see docs/wrapp/syntax.md § "Words and quoting"
@Suite struct WordTests {
  @Test func splitsWordsOnSpacesAndTabs() throws {
    let parsed = try node("ADD  a\tb   c")
    #expect(parsed.keyword == "ADD")
    #expect(words(parsed) == ["a", "b", "c"])
  }

  @Test func quotesMakeOneWordOfWhatsBetweenThem() throws {
    #expect(words(try node(#"ADD "a b" c"#)) == ["a b", "c"])
  }

  @Test func quotesJoinTheTextAroundThem() throws {
    let parsed = try node(#"ADD files="a b;*.hs""#)
    #expect(words(parsed) == ["files=a b;*.hs"])
    guard case .word(let word) = parsed.items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(word.text == #"files="a b;*.hs""#)
  }

  @Test func aDoubledQuoteInsideQuotesIsAQuote() throws {
    #expect(words(try node(#"ADD "say ""hi""""#)) == [#"say "hi""#])
  }

  @Test func emptyQuotesAreAnEmptyWord() throws {
    let parsed = try node(#"ADD """#)
    guard case .word(let word) = parsed.items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(word.pieces == [.text("")])
  }

  @Test func aValueIsAPieceOfItsWord() throws {
    let parsed = try node(#"ADD ${input.disc}/Data "${state.attempt} of 3""#)
    guard case .word(let first) = parsed.items[0], case .word(let second) = parsed.items[1]
    else {
      Issue.record("not words")
      return
    }
    #expect(
      first.pieces == [
        .value(Expression(text: "input.disc", location: location(1, 7))), .text("/Data"),
      ])
    #expect(
      second.pieces == [
        .value(Expression(text: "state.attempt", location: location(1, 27))), .text(" of 3"),
      ])
  }

  @Test func aQuotedWordThatsOneValueIsJustTheValue() throws {
    let parsed = try node(#"ADD "${const.dir}""#)
    guard case .word(let word) = parsed.items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(word.pieces == [.value(Expression(text: "const.dir", location: location(1, 8)))])
  }

  @Test func aValueRunsToItsMatchingBraceAndItsQuotesDontEndTheWord() throws {
    let parsed = try node(#"SET "a ${ {x: "}"}.x } b" c"#)
    #expect(parsed.items.count == 2)
    guard case .word(let word) = parsed.items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(
      word.pieces == [
        .text("a "), .value(Expression(text: #" {x: "}"}.x "#, location: location(1, 10))),
        .text(" b"),
      ])
  }

  @Test func aDoubledDollarIsADollar() throws {
    #expect(words(try node("ADD $$HOME a$$b")) == ["$HOME", "a$b"])
  }

  @Test func aDollarFollowedByAnythingElseIsAnError() throws {
    let tree = parse("ADD $HOME \"x$\"")
    #expect(tree.problems.map(\.check) == ["bad-dollar", "bad-dollar"])
    #expect(tree.problems[0].location == location(1, 5))
    #expect(tree.problems[0].message.contains("$$"))
    #expect(words(try #require(tree.nodes[safe: 0])) == ["$HOME", "x$"])
  }

  @Test func aHashStartingAWordStartsAComment() throws {
    let parsed = try node("ADD a b   # copies a  ")
    #expect(words(parsed) == ["a", "b"])
    #expect(parsed.comment == "# copies a")
  }

  @Test func aHashInsideAWordOrQuotesIsOrdinary() throws {
    let parsed = try node(##"ADD a#b "# not a comment""##)
    #expect(words(parsed) == ["a#b", "# not a comment"])
    #expect(parsed.comment == nil)
  }

  @Test func aCommentLineIsNoNode() throws {
    let tree = parse("# a comment\n   # another\nADD a")
    #expect(tree.nodes.map(\.keyword) == ["ADD"])
    #expect(try #require(tree.nodes[safe: 0]).location == location(3, 1))
  }

  @Test func aLoneBackslashContinuesTheLine() throws {
    let parsed = try node("ADD a \\\n    b\t\\\n c")
    #expect(words(parsed) == ["a", "b", "c"])
    #expect(parsed.lineRange == 1...3)
  }

  @Test func aLineThatsOnlyABackslashDoesntContinue() throws {
    let tree = parse("  \\\nADD a")
    #expect(tree.nodes.map(\.keyword) == ["\\", "ADD"])
    #expect(try #require(tree.nodes[safe: 1]).location == location(2, 1))
    #expect(try #require(tree.nodes[safe: 1]).lineRange == 2...2)
  }

  @Test func anUnclosedQuoteSkipsTheLinesItContinuesOnto() throws {
    let tree = parse("ADD \"a \\\n  b\nADD c")
    #expect(tree.problems.map(\.check) == ["unclosed-quote"])
    #expect(tree.nodes.map(\.keyword) == ["ADD", "ADD"])
  }

  @Test func aBackslashThatsPartOfAWordIsOrdinary() throws {
    let tree = parse(#"ADD setup.exe C:\Games\Drift\"# + "\nADD b")
    #expect(tree.nodes.count == 2)
    #expect(words(try #require(tree.nodes[safe: 0])) == ["setup.exe", #"C:\Games\Drift\"#])
  }

  @Test func aQuotedBackslashDoesntContinueTheLine() throws {
    let tree = parse("ADD a \"\\\"\nADD b")
    #expect(tree.nodes.count == 2)
    #expect(words(try #require(tree.nodes[safe: 0])) == ["a", "\\"])
  }

  @Test func aContinuationSkipsCommentLinesAsADockerfileDoes() throws {
    let parsed = try node("ADD a \\\n  # about b\n  b")
    #expect(words(parsed) == ["a", "b"])
    #expect(parsed.lineRange == 1...3)
  }

  @Test func anUnclosedQuoteIsReportedAndTheNextLineStillParsed() throws {
    let tree = parse("ADD \"a b\nADD c")
    #expect(tree.problems.map(\.check) == ["unclosed-quote"])
    #expect(tree.problems[0].location == location(1, 5))
    #expect(tree.nodes.count == 2)
    #expect(words(try #require(tree.nodes[safe: 0])) == ["a b"])
    #expect(words(try #require(tree.nodes[safe: 1])) == ["c"])
  }

  @Test func anUnclosedValueIsReported() throws {
    let tree = parse("ADD ${input.disc\nADD c")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket"])
    #expect(tree.problems[0].location == location(1, 5))
    #expect(tree.nodes.count == 2)
  }

  @Test func anEqualsSignInsideAWordIsOrdinary() throws {
    let parsed = try node("RUN2 --mount=type=bind,source=a,target=b x=y")
    #expect(parsed.assignment == nil)
    #expect(words(parsed) == ["x=y"])
    #expect(options(parsed).first?.name == "mount")
  }
}
