import Testing
import WrappaSyntax
import WrappaTestSupport

@testable import WrappaPlanner

/// The file as fmt writes it, which formatting again must leave as it is.
private func formatted(_ text: String, sourceLocation: Testing.SourceLocation = #_sourceLocation)
  throws -> String
{
  let once = try Formatter.format(text, file: "app.wap")
  let twice = try Formatter.format(once.text, file: "app.wap")
  #expect(twice.text == once.text, "formatting again changed it", sourceLocation: sourceLocation)
  return once.text
}

/// docs/cli/fmt.md § "The style"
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
    #expect(try formatted("use ./m.wap directly\n") == "USE ./m.wap DIRECTLY\n")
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

  /// docs/cli/fmt.md § "The style" - an `ON … THEN` kept on one line, each statement on it
  /// written as it is on a line of its own.
  @Test func aThenStaysOnItsLine() throws {
    #expect(
      try formatted("STAGE a\non signal  x   then   trigger  y  --b=1 # why\nend\n")
        == "STAGE a\n  ON SIGNAL x THEN TRIGGER y --b=1 # why\nEND\n")
    #expect(
      try formatted("on condition var.a  and var.b then set c = not var.d\n")
        == "ON CONDITION var.a AND var.b THEN SET c = NOT var.d\n")
    #expect(
      try formatted("ON SIGNAL x \\\nthen \\\n  RUN echo   then  as y\n")
        == "ON SIGNAL x \\\n    THEN \\\n    RUN echo   then  as y\n")
  }

  @Test func aRegisteredInstructionsNameIsLowerCaseWhereDefined() throws {
    #expect(
      try formatted("register instruction Do-It tools/do-it\n")
        == "REGISTER INSTRUCTION do-it tools/do-it\n")
  }

  /// docs/wrapp/syntax.md § "Names and `AS`" - `wrappa fmt` writes it `AS`.
  @Test func asIsUpperCaseWhereverItEndsALine() throws {
    #expect(try formatted("USE ./m.wap as m\n") == "USE ./m.wap AS m\n")
    #expect(
      try formatted("STAGE a\n  RUN --detach sleep 30 \\\n      as sleeper\nEND\n")
        == "STAGE a\n  RUN --detach sleep 30 \\\n      AS sleeper\nEND\n")
    #expect(try formatted("STAGE a\n  RUN say as is\nEND\n") == "STAGE a\n  RUN say as is\nEND\n")
  }

  /// docs/wrapp/syntax.md § "Case"
  @Test func operatorsAreUpperCaseInsideAValueAsAnywhere() throws {
    #expect(
      try formatted("TRIGGER s --when=${var.a and not var.b}\n")
        == "TRIGGER s --when=${var.a AND NOT var.b}\n")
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

/// docs/cli/fmt.md § "The style"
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

/// docs/cli/fmt.md § "The style" - every stage above the first top-level step.
@Suite struct FormatterStageTests {
  @Test func aStepsLeadingCommentsStayWithIt() throws {
    #expect(
      try formatted("# adds\nADD a b\n# the stage\nSTAGE s\nEND\n")
        == "# the stage\nSTAGE s\nEND\n\n# adds\nADD a b\n")
  }

  /// docs/cli/fmt.md § "The style" - a step here is a statement that runs a process or
  /// changes the tree.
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

/// docs/cli/fmt.md § "The style" - where a code instruction's program gave none, fmt keeps
/// the file's indentation for it, and says so.
@Suite struct FormatterUnplacedTests {
  @Test func aLineWithNoSignatureKeepsItsIndentationAndSaysSo() throws {
    let text = "USE wine\nSTAGE a\n      wine::prefix   --create  \nrun x\nEND\n"
    let result = try Formatter.format(text, file: "app.wap")
    #expect(result.text == "USE wine\n\nSTAGE a\n      WINE::PREFIX   --create  \n  RUN x\nEND\n")
    #expect(result.notes.map(\.check) == ["signature-unknown"])
    #expect(result.notes.first?.location?.line == 3)
  }

  @Test func aProgramsInstructionHasNoSignatureYet() throws {
    let text = "REGISTER INSTRUCTION do-it tools/do-it\nSTAGE a\n do-it  as  x\nEND\n"
    let result = try Formatter.format(text, file: "app.wap")
    #expect(result.text.contains("\n DO-IT  as  x\n"))
    #expect(result.notes.count == 1)
  }

  /// A file that doesn't parse isn't formatted.
  @Test func aFileThatDoesntParseFails() {
    #expect(throws: FormatFailed.self) { try Formatter.format("STAGE a\n", file: "app.wap") }
  }
}

/// What a file means, as far as the syntax says: each node's keyword, its words and
/// options piece by piece, its expressions (case and spacing aside, outside quoted text),
/// its raw command exactly, its name, its body and its branches.
private func meaning(_ nodes: [Node]) -> [String] {
  nodes.flatMap { node -> [String] in
    let keyword = node.keyword.uppercased()
    var items = node.items.enumerated().map { item(keyword, $0.offset, $0.element) }
    // The formatter writes `--detach` first, and where it's written means nothing.
    if keyword == "RUN", let detach = items.firstIndex(of: "--detach") {
      items.insert(items.remove(at: detach), at: 0)
    }
    var parts = [keyword] + items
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
      let closing = branch.keyword.uppercased()
      parts += [closing] + branch.items.enumerated().map { item(closing, $0.offset, $0.element) }
      parts += (branch.expression.map { [squeezed($0)] } ?? []) + meaning(branch.body)
    }
    return parts
  }
}

/// The bare words whose case means nothing: a signature's connecting words, a watcher's,
/// and the name `REGISTER INSTRUCTION` defines.
private let caseless: Set<String> = [
  "from", "in", "directly", "on", "log", "matches", "contains", "process", "var", "change",
  "manual", "trigger", "condition", "output", "exit", "window", "quiet", "file", "signal",
  // The event fmt/code-instruction-with hears: an instruction's events are read in any case.
  "installed",
]

private func item(_ keyword: String, _ index: Int, _ item: Item) -> String {
  switch item {
  case .word(let word):
    let text = pieces(word.pieces)
    let isCaseless =
      word.literal.map { caseless.contains($0.lowercased()) } ?? false
      || (keyword == "REGISTER INSTRUCTION" && index == 0)
    return isCaseless ? text.lowercased() : text
  case .option(let option):
    switch option.value {
    case nil: return "--" + option.name
    case .word(let word)?: return "--\(option.name)=\(pieces(word.pieces))"
    case .expression(let expression)?: return "--\(option.name)=\(squeezed(expression))"
    }
  }
}

/// A word's pieces exactly, its values' expressions with case and spacing aside.
private func pieces(_ pieces: [Piece]) -> String {
  pieces.map { piece in
    switch piece {
    case .text(let text): "t(\(text))"
    case .value(let expression): "v(\(squeezed(expression)))"
    }
  }.joined()
}

/// An expression with its case and spacing aside, outside quoted text.
private func squeezed(_ expression: Expression) -> String {
  var result = ""
  var inQuote = false
  var blank = false
  for character in expression.text {
    if inQuote {
      result.append(character)
      inQuote = character != "\""
    } else if character == " " || character == "\t" || character == "\n" {
      blank = true
    } else {
      if blank && !result.isEmpty { result += " " }
      blank = false
      inQuote = character == "\""
      result += character.lowercased()
    }
  }
  return result
}

/// docs/cli/fmt.md § "The style" - this never changes what anything reads.
@Suite struct FormatterMeaningTests {
  @Test(.timeLimit(.minutes(1)), arguments: try FixtureCase.all(in: "fmt"))
  func formattingChangesNothingTheParserReads(fixture: FixtureCase) throws {
    let input = try fixture.text("input.wap")
    let output = try Formatter.format(input, file: "app.wap").text
    let before = Parser.parse(input, file: "app.wap", signatures: Signatures())
    let after = Parser.parse(output, file: "app.wap", signatures: Signatures())
    #expect(after.problems.isEmpty)
    // Stages may move above the top-level steps; the rest of the top level, and the
    // stages among themselves, keep their order.
    let isStage = { (node: Node) in node.keyword.uppercased() == "STAGE" }
    #expect(
      meaning(before.nodes.filter(isStage)) == meaning(after.nodes.filter(isStage)))
    #expect(
      meaning(before.nodes.filter { !isStage($0) }) == meaning(after.nodes.filter { !isStage($0) }))
  }

  @Test func theMeaningCheckSeesAChangedWord() throws {
    let one = Parser.parse("ADD \"a\" b\n", file: "app.wap", signatures: Signatures())
    let other = Parser.parse("ADD \"A\" b\n", file: "app.wap", signatures: Signatures())
    #expect(meaning(one.nodes) != meaning(other.nodes))
    let quoted = Parser.parse("CONST x = \"a  b\"\n", file: "app.wap", signatures: Signatures())
    let squeezedOne = Parser.parse(
      "CONST x = \"a b\"\n", file: "app.wap", signatures: Signatures())
    #expect(meaning(quoted.nodes) != meaning(squeezedOne.nodes))
  }
}

/// Fixes from the fmt review.
@Suite struct FormatterReviewTests {
  /// docs/cli/fmt.md § "The style" - a `${…}`'s spacing is kept as written.
  @Test func aValuesSpacingIsKeptInAnExpression() throws {
    #expect(try formatted("CONST x = ${a   and   b}  +  1\n") == "CONST x = ${a   AND   b} + 1\n")
  }

  @Test func aBackslashBeforeBlankLinesEndingTheFileIsDropped() throws {
    #expect(try formatted("ADD a b \\\n\n") == "ADD a b\n")
    #expect(try formatted("ADD a b \\\n\nADD c d\n") == "ADD a b\nADD c d\n")
  }

  /// A one-line signal's `ON CONDITION` watcher is an expression.
  @Test func aSignalsConditionIsAnExpression() throws {
    #expect(
      try formatted("SIGNAL s on condition var.a and not var.b\n")
        == "SIGNAL s ON CONDITION var.a AND NOT var.b\n")
  }

  /// docs/wrapp/syntax.md § "Names' rules" - a letter in a name is an ASCII one.
  @Test func aNameThatIsntASCIIIsLeftAsWritten() throws {
    #expect(
      try formatted("REGISTER INSTRUCTION Ünïcode\nEND\n") == "REGISTER INSTRUCTION Ünïcode\nEND\n")
  }
}
