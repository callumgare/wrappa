import Testing
import WrappaSyntax

/// docs/wrapp/syntax.md § "A command as a block"
@Suite struct RawBlockTests {
  @Test func theLinesBelowAreTheCommand() throws {
    let parsed = try node("RUN\n  echo foo\n  echo bar\nEND")
    #expect(rawText(parsed) == "echo foo\necho bar")
    #expect(parsed.raw?.block?.rows == 2...3)
    #expect(parsed.raw?.location == location(2, 3))
    #expect(parsed.endLocation == location(4, 1))
    #expect(parsed.body ?? [] == [])
  }

  @Test func optionsStayOnTheFirstLine() throws {
    let parsed = try node("RUN --network --timeout=5m   # fetches\n  make\nEND")
    #expect(options(parsed).map(\.name) == ["network", "timeout"])
    #expect(rawText(parsed) == "make")
  }

  @Test func aStartsNameStaysOnTheFirstLine() throws {
    let parsed = try node("RUN --detach AS server\n  cd tools\n  ./serve AS is\nEND")
    #expect(parsed.asName?.literal == "server")
    #expect(rawText(parsed) == "cd tools\n./serve AS is")
  }

  @Test func whatFollowsIsAStatement() {
    let tree = parse("RUN\n  make\nEND\nADD a")
    #expect(tree.problems == [])
    #expect(tree.nodes.map(\.keyword) == ["RUN", "ADD"])
  }

  @Test func aCommandOnTheLineIsNoBlock() throws {
    #expect(try node("RUN make").raw?.block == nil)
    let continued = try node("RUN \\\n  make")
    #expect(continued.raw?.block == nil)
    #expect(rawText(continued) == "make")
  }

  @Test func onlyAnUpperCaseENDAloneEndsIt() throws {
    let parsed = try node("RUN\n  end\n  echo END\n  END=1\n  WITH a\nEND   # done")
    #expect(rawText(parsed) == "end\necho END\nEND=1\nWITH a")
  }

  /// docs/wrapp/syntax.md § "`WITH`: what's attached to a statement"
  @Test func withOpensASecondPart() throws {
    let parsed = try node(
      "RUN --timeout=5m\n  a\n  b\nWITH   # watched\n  ON EXIT THEN STOP\n  MOUNT bind\nEND")
    #expect(rawText(parsed) == "a\nb")
    #expect(parsed.body ?? [] == [])
    #expect(parsed.branches.map(\.keyword) == ["WITH"])
    #expect(parsed.branches.first?.body.map(\.keyword) == ["ON", "MOUNT"])
    #expect(parsed.endLocation == location(7, 1))
  }

  @Test func withIsOnlyALineOfItsOwnInUpperCase() throws {
    let parsed = try node("RUN\n  with\n  echo WITH\n  WITH=1\nEND")
    #expect(rawText(parsed) == "with\necho WITH\nWITH=1")
    #expect(parsed.branches == [])
    // A one-line command is never searched for it.
    #expect(rawText(try node("RUN echo WITH")) == "echo WITH")
  }

  @Test func aWithLeftOpenIsReported() {
    let tree = parse("RUN\n  a\nWITH\n  ON EXIT THEN STOP")
    #expect(tree.problems.map(\.check) == ["unclosed-body"])
  }

  @Test func onlyTheSharedIndentationIsDropped() throws {
    let parsed = try node("RUN\n    if a; then\n      b\n\n    fi\nEND")
    #expect(rawText(parsed) == "if a; then\n  b\n\nfi")
  }

  @Test func commentsAroundTheCommandArentItsOwn() throws {
    let parsed = try node("RUN\n\n  # first\n  a\n  # it's between\n  b\n  # last\nEND")
    #expect(rawText(parsed) == "a\n# it's between\nb")
    #expect(parsed.raw?.block?.rows == 4...6)
  }

  @Test func aQuoteRunsOverLines() throws {
    let parsed = try node("RUN\n  echo 'a\n  ${x}' ${y}\nEND")
    #expect(rawText(parsed) == "echo 'a\n{x|single}' {y|none}")
  }

  @Test func aCommentEndsWithItsLine() throws {
    #expect(rawText(try node("RUN\n  a # it's\n  b ${x}\nEND")) == "a # it's\nb {x|none}")
  }

  @Test func aLoneBackslashJoinsLinesWithOneSpace() throws {
    let parsed = try node("RUN\n  wine a.exe \\\n    /s\n  make\nEND")
    #expect(rawText(parsed) == "wine a.exe /s\nmake")
    #expect(try #require(parsed.raw?.block).laterLines.count == 1)
  }

  @Test func aHeredocsLinesAreItsText() throws {
    let parsed = try node("RUN\n  cat <<'EOF' > a\n  it's # one\n  EOF\n  b ${x}\nEND")
    #expect(rawText(parsed) == "cat <<'EOF' > a\nit's # one\nEOF\nb {x|none}")
  }

  @Test func aShiftOrAHereStringStartsNoHeredoc() throws {
    let parsed = try node("RUN\n  echo $((1 << 2))\n  cat <<< a\n  b ${x}\nEND")
    #expect(rawText(parsed)?.hasSuffix("b {x|none}") == true)
  }

  @Test func aValueInAHeredocIsAnError() {
    #expect(checks("RUN\n  cat <<A\n  ${x}\n  A\nEND") == ["value-in-unsupported-quoting"])
  }

  @Test func anUnclosedQuoteOrHeredocIsAnError() {
    #expect(checks("RUN\n  echo 'a\nEND\nADD b") == ["unclosed-quote"])
    #expect(checks("RUN\n  cat <<A\n  b\nEND\nADD b") == ["unclosed-quote"])
  }

  @Test func aBlockWithNoENDIsUnclosed() {
    let tree = parse("RUN\n  make\nADD b")
    #expect(tree.problems.map(\.check) == ["unclosed-body"])
    #expect(tree.problems.first?.location == location(1, 1))
  }

  @Test func eachLaterCommandIsKeptApart() throws {
    let lines = try #require(
      try node("RUN\n  a\n  b 'c\n  d'\n\n  # e\n  f\nEND").raw?.block
    ).laterLines
    #expect(lines.map(\.location) == [location(3, 3), location(7, 3)])
  }

  @Test func aLaterCommandStartsPastItsIndentation() throws {
    let block = try #require(try node("RUN\n  if a; then\n    b\n  fi\nEND").raw?.block)
    #expect(block.laterLines.first?.parts == [.text("b")])
    #expect(block.laterLines.first?.location == location(3, 5))
  }

  @Test func aLastLineInAQuoteIsntAComment() throws {
    let parsed = try node("RUN\n  a '\n  # b'\n  # after\nEND")
    #expect(rawText(parsed) == "a '\n# b'")
  }

  @Test func aHeredocEndsAsTheShellSays() throws {
    let joined = try node("RUN\n  cat <<A\n  b\\\n  A\n  A\n  c ${x}\nEND")
    #expect(rawText(joined) == "cat <<A\nb\\\nA\nA\nc {x|none}")
    let two = try node("RUN\n  cat <<A - <<-'B'\n  it's\n  A\n  \tb\n  \tB\n  c ${x}\nEND")
    #expect(rawText(two)?.hasSuffix("c {x|none}") == true)
  }

  @Test func aValueTheShellMightReadTwoWaysIsAnError() {
    for command in [
      "echo $${x:-${v}}", "echo $$${v}", "echo $(( (a) ) ${v})",
      "echo $(cat <<A\n  it's\n  A\n  ) ${v}",
    ] {
      #expect(checks("RUN\n  \(command)\nEND") == ["value-in-unsupported-quoting"], "\(command)")
    }
    #expect(checks("RUN\n  echo `a\nEND") == ["unclosed-quote"])
  }

  @Test func aBlockInsideABodyClosesOnlyItself() {
    let tree = parse("STAGE a\n  RUN\n    make\n  END\n  ADD b\nEND")
    #expect(tree.problems == [])
    #expect(tree.nodes.first?.body?.map(\.keyword) == ["RUN", "ADD"])
  }
}
