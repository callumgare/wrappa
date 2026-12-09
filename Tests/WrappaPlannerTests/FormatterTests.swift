import Testing
import WrappaSyntax
import WrappaTestSupport

@testable import WrappaPlanner

/// The file as fmt writes it, which formatting again must leave as it is.
private func formatted(_ text: String, sourceLocation: Testing.SourceLocation = #_sourceLocation)
  throws -> String
{
  let once = try Formatter.format(text, file: "Wrappfile")
  let twice = try Formatter.format(once.text, file: "Wrappfile")
  #expect(twice.text == once.text, "formatting again changed it", sourceLocation: sourceLocation)
  return once.text
}

/// docs/cli.md § "The style"
@Suite struct FormatterCaseTests {
  @Test func keywordsAndClosingLinesAreUpperCase() throws {
    #expect(
      try formatted("stage a\n  if x\n  else   if y\n  else\n  end\nend\n")
        == "STAGE a\n  IF x\n  ELSE IF y\n  ELSE\n  END\nEND\n")
  }

  @Test func connectingWordsAreUpperCaseAndTheirArgumentsKeepTheirs() throws {
    #expect(try formatted("STAGE a from Base\nEND\n") == "STAGE a FROM Base\nEND\n")
    #expect(
      try formatted("STAGE a\n  for x in [1]\n  END\nEND\n")
        == "STAGE a\n  FOR x IN [1]\n  END\nEND\n")
    #expect(try formatted("use ./m.wrappfile directly\n") == "USE ./m.wrappfile DIRECTLY\n")
  }

  /// docs/extensions/extension-points.md § "REGISTER WATCHABLE" - a watchable's keyword
  /// is written in upper case by convention.
  @Test func aWatchersKeywordAndConnectingWordsAreUpperCase() throws {
    #expect(
      try formatted("STAGE a\n  on log \"x.log\" matches \"done\"\n  END\nEND\n")
        == "STAGE a\n  ON LOG \"x.log\" MATCHES \"done\"\n  END\nEND\n")
    #expect(
      try formatted("SIGNAL s on process installer --end\n")
        == "SIGNAL s ON PROCESS installer --end\n")
    #expect(try formatted("SIGNAL s on manual trigger\n") == "SIGNAL s ON MANUAL TRIGGER\n")
  }

  @Test func aRegisteredInstructionsNameIsLowerCaseWhereDefined() throws {
    #expect(
      try formatted("register instruction Do-It tools/do-it\n")
        == "REGISTER INSTRUCTION do-it tools/do-it\n")
  }

  /// docs/wrappfile/syntax.md § "Names and `AS`" - `wrappa fmt` writes it `AS`.
  @Test func asIsUpperCaseWhereverItEndsALine() throws {
    #expect(try formatted("USE ./m.wrappfile as m\n") == "USE ./m.wrappfile AS m\n")
    #expect(
      try formatted("STAGE a\n  START sleep 30 \\\n      as sleeper\nEND\n")
        == "STAGE a\n  START sleep 30 \\\n      AS sleeper\nEND\n")
    #expect(try formatted("STAGE a\n  RUN say as is\nEND\n") == "STAGE a\n  RUN say as is\nEND\n")
  }

  /// docs/wrappfile/syntax.md § "Case"
  @Test func operatorsAreUpperCaseInsideAValueAsAnywhere() throws {
    #expect(
      try formatted("TRIGGER s --when=${state.a and not state.b}\n")
        == "TRIGGER s --when=${state.a AND NOT state.b}\n")
    #expect(
      try formatted("STAGE a\n  RUN echo ${const.a or const.b} \"${true}\"\nEND\n")
        == "STAGE a\n  RUN echo ${const.a OR const.b} \"${true}\"\nEND\n")
    #expect(
      try formatted("TRIGGER s --data={ok: TRUE, in:  Null}\n")
        == "TRIGGER s --data={ok: true, in:  null}\n")
  }

  @Test func quotedTextKeysAndNamesKeepTheirCase() throws {
    #expect(
      try formatted("IF const.in == \"and or\" or const.x.Null\nEND\n")
        == "IF const.in == \"and or\" OR const.x.Null\nEND\n")
    #expect(
      try formatted("CONST x = {in: 1, True: false, \"has\": NULL}\n")
        == "CONST x = {in: 1, True: false, \"has\": null}\n")
    #expect(try formatted("CONST x = wine::const.And\n") == "CONST x = wine::const.And\n")
  }

  /// A word that isn't an expression is read by its slot, so `True` may be text.
  @Test func aWordIsNeverAnExpression() throws {
    #expect(try formatted("APP --name=True\n") == "APP --name=True\n")
    #expect(try formatted("LAUNCH MacOS/run = and\n") == "LAUNCH MacOS/run = and\n")
  }
}

/// docs/cli.md § "The style"
@Suite struct FormatterSpacingTests {
  @Test func oneSpaceBetweenWordsTabsIncluded() throws {
    #expect(try formatted("ADD\ta.txt\t\t  b.txt\n") == "ADD a.txt b.txt\n")
    #expect(try formatted("CONST  x   =  1 +   2\n") == "CONST x = 1 + 2\n")
    #expect(try formatted("ADD \"a  b\" c\n") == "ADD \"a  b\" c\n")
  }

  @Test func aCommentKeepsItsDistanceAndText() throws {
    #expect(try formatted("add a b      #  Note  \n") == "ADD a b      #  Note\n")
    #expect(try formatted("CONST x = 1\t# one\n") == "CONST x = 1\t# one\n")
  }

  @Test func aRawCommandIsKeptAsWritten() throws {
    #expect(
      try formatted("STAGE a\n  run   make  'a  b'  #x  \nEND\n")
        == "STAGE a\n  RUN make  'a  b'  #x\nEND\n")
    // A blank a `\` escapes is the shell's, so it stays.
    #expect(try formatted("STAGE a\n  RUN echo a\\ \nEND\n") == "STAGE a\n  RUN echo a\\ \nEND\n")
    #expect(
      try formatted("STAGE a\n  RUN echo 'a\\'  \nEND\n") == "STAGE a\n  RUN echo 'a\\'\nEND\n")
  }

  @Test func aContinuedLineIsIndentedFourPastItsInstruction() throws {
    #expect(
      try formatted("STAGE a\nRUN make \\\n# a comment between\n --quiet\nEND\n")
        == "STAGE a\n  RUN make \\\n      # a comment between\n      --quiet\nEND\n")
  }

  @Test func anExpressionInBracketsKeepsItsIndentPastItsLine() throws {
    #expect(
      try formatted("STAGE a\n    CONST x = {\n      a: TRUE,   # c\n    }\nEND\n")
        == "STAGE a\n  CONST x = {\n    a: true,   # c\n  }\nEND\n")
    #expect(
      try formatted("TRIGGER s --data=[\n    1,\n  2] --x\n")
        == "TRIGGER s --data=[\n    1,\n  2] --x\n")
  }

  @Test func aBodyHasNoBlankLineAtItsStartOrEnd() throws {
    #expect(
      try formatted("\n\nSTAGE a\n\n  RUN a\n\n  # c\n\nEND\n\n\n")
        == "STAGE a\n  RUN a\n\n  # c\nEND\n")
  }

  @Test func linesEndWithOneLineBreak() throws {
    #expect(try formatted("ADD a b\r\nADD c d") == "ADD a b\nADD c d\n")
    #expect(try formatted("") == "")
  }
}

/// docs/cli.md § "The style" - every stage above the first top-level step.
@Suite struct FormatterStageTests {
  @Test func aStepsLeadingCommentsStayWithIt() throws {
    #expect(
      try formatted("# adds\nADD a b\n# the stage\nSTAGE s\nEND\n")
        == "# the stage\nSTAGE s\nEND\n\n# adds\nADD a b\n")
  }

  /// docs/wrappfile/blocks-and-scope.md § "The top level" - the steps (ADD, RUN, EDIT),
  /// and START, STOP, WAIT, MOUNT and UNMOUNT.
  @Test func onlyAStepIsMovedPast() throws {
    #expect(
      try formatted("APP --name=A\nLAUNCH x\nSTAGE s\nEND\n")
        == "APP --name=A\nLAUNCH x\n\nSTAGE s\nEND\n")
    #expect(
      try formatted("IF x\n  RUN a\nEND\nSTAGE s\nEND\n") == "STAGE s\nEND\n\nIF x\n  RUN a\nEND\n")
    #expect(
      try formatted("TOOL-STEP\nSTAGE s\nEND\nREGISTER INSTRUCTION tool-step\nEND\n")
        == "STAGE s\nEND\n\nTOOL-STEP\nREGISTER INSTRUCTION tool-step\nEND\n")
  }
}

/// docs/cli.md § "The style" - where a code instruction's program gave none, fmt keeps
/// the file's indentation for it, and says so.
@Suite struct FormatterUnplacedTests {
  @Test func aLineWithNoSignatureKeepsItsIndentationAndSaysSo() throws {
    let text = "USE wine\nSTAGE a\n      wine::prefix   --create  \nrun x\nEND\n"
    let result = try Formatter.format(text, file: "Wrappfile")
    #expect(result.text == "USE wine\n\nSTAGE a\n      WINE::PREFIX   --create  \n  RUN x\nEND\n")
    #expect(result.notes.map(\.check) == ["signature-unknown"])
    #expect(result.notes.first?.location?.line == 3)
  }

  @Test func aProgramsInstructionHasNoSignatureYet() throws {
    let text = "REGISTER INSTRUCTION do-it tools/do-it\nSTAGE a\n do-it  as  x\nEND\n"
    let result = try Formatter.format(text, file: "Wrappfile")
    #expect(result.text.contains("\n DO-IT  as  x\n"))
    #expect(result.notes.count == 1)
  }

  /// A file that doesn't parse isn't formatted.
  @Test func aFileThatDoesntParseFails() {
    #expect(throws: FormatFailed.self) { try Formatter.format("STAGE a\n", file: "Wrappfile") }
  }
}

/// What a file means, as far as the syntax says: each node's keyword, its words and
/// options (case aside: keywords and connecting words are case-insensitive), its
/// expressions with their spacing and case aside, its raw command exactly, and its body.
private func meaning(_ nodes: [Node]) -> [String] {
  nodes.flatMap { node -> [String] in
    var parts = [node.keyword.uppercased()]
    for item in node.items {
      switch item {
      case .word(let word): parts.append(word.text.lowercased())
      case .option(let option):
        switch option.value {
        case nil: parts.append("--" + option.name)
        case .word(let word)?: parts.append("--\(option.name)=\(word.text.lowercased())")
        case .expression(let expression)?: parts.append("--\(option.name)=\(squeezed(expression))")
        }
      }
    }
    parts += [node.assignment, node.expression].compactMap { $0.map(squeezed) }
    parts +=
      node.raw.map { raw in
        [
          raw.parts.map { part in
            switch part {
            case .text(let text): text
            case .value(let expression, let quoting): "${\(squeezed(expression))|\(quoting)}"
            }
          }.joined()
        ]
      } ?? []
    parts += node.asName.map { ["AS " + $0.text] } ?? []
    parts += ["{"] + meaning(node.body ?? []) + ["}"]
    for branch in node.branches {
      parts += [branch.keyword.uppercased()] + (branch.expression.map { [squeezed($0)] } ?? [])
      parts += meaning(branch.body)
    }
    return parts
  }
}

private func squeezed(_ expression: Expression) -> String {
  expression.text.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
    .joined(separator: " ")
}

/// docs/cli.md § "The style" - this never changes what anything reads.
@Suite struct FormatterMeaningTests {
  @Test(arguments: try FixtureCase.all(in: "fmt"))
  func formattingChangesNothingTheParserReads(fixture: FixtureCase) throws {
    let input = try fixture.text("input.wrappfile")
    let output = try Formatter.format(input, file: "Wrappfile").text
    let before = Parser.parse(input, file: "Wrappfile", signatures: Signatures())
    let after = Parser.parse(output, file: "Wrappfile", signatures: Signatures())
    #expect(after.problems.isEmpty)
    // Stages may move above the top-level steps, so the top level is compared as a set
    // of its nodes, each in the order written.
    let sortedMeaning = { (tree: SyntaxTree) in
      tree.nodes.map { meaning([$0]) }.sorted { "\($0)" < "\($1)" }
    }
    #expect(sortedMeaning(before) == sortedMeaning(after))
  }
}
