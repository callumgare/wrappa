import Testing

@testable import WrappaPlanner

/// Each span as `<scope> <its text>`, in order: `instruction RUN`.
private func parts(_ text: String, as mode: HighlightMode = .file) -> [String] {
  let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map {
    Array($0.unicodeScalars)
  }
  return Highlighter.highlight(text, as: mode).map { span in
    let line = lines[span.line - 1]
    let start = span.column - 1
    var written = String.UnicodeScalarView()
    written.append(contentsOf: line[start..<start + span.length])
    return "\(span.scope) " + String(written)
  }
}

/// docs/language-support.md § "What's highlighted"
@Suite struct HighlighterTests {
  @Test func aStatementsKeywordIsItsInstruction() {
    #expect(parts("RUN make") == ["instruction RUN", "shellCommand make"])
    #expect(
      parts("register instruction X\nEND") == [
        "instruction register", "instruction instruction", "control END",
      ])
  }

  @Test func onlyAStatementsFirstWordIsAKeyword() {
    #expect(parts("ADD a \\\n  b /c") == ["instruction ADD", "lineContinuation \\"])
  }

  @Test func aModulesNamespaceIsApartFromItsInstruction() {
    #expect(
      parts("WINE::PREFIX --create") == [
        "namespace WINE", "instruction PREFIX", "option --create",
      ])
  }

  @Test func closingWordsAndEndAreControl() {
    #expect(
      parts("IF true\nELSE IF false\nELSE\nEND") == [
        "instruction IF", "constant true", "control ELSE", "control IF", "constant false",
        "control ELSE", "control END",
      ])
    #expect(
      parts("REPEAT\nUNTIL var.done") == [
        "instruction REPEAT", "control UNTIL", "valueNamespace var", "name done",
      ])
  }

  @Test func aThenIsControlAndItsStatementItsOwn() {
    #expect(
      parts("ON SIGNAL x THEN TRIGGER y --z=${event.a}") == [
        "instruction ON", "instruction SIGNAL", "control THEN", "instruction TRIGGER",
        "option --z=", "interpolationBegin ${", "valueNamespace event", "name a",
        "interpolationEnd }",
      ])
    #expect(
      parts("ON CONDITION var.a THEN RUN x") == [
        "instruction ON", "instruction CONDITION", "valueNamespace var", "name a",
        "control THEN", "instruction RUN", "shellCommand x",
      ])
  }

  @Test func aHashInAWordsValueIsText() {
    #expect(
      parts("ADD ${a #b} /c") == [
        "instruction ADD", "interpolationBegin ${", "name a", "name b", "interpolationEnd }",
      ])
  }

  @Test func asAndItsName() {
    #expect(parts("CONST x = 1 AS y").suffix(2) == ["asKeyword AS", "declaredName y"])
    #expect(parts("STORE saves AS s") == ["instruction STORE", "asKeyword AS", "declaredName s"])
  }

  @Test func aLoneEqualsAndAnExpressionsParts() {
    #expect(
      parts("CONST n = var.count + 2 == 3 AND NOT false") == [
        "instruction CONST", "assignment =", "valueNamespace var", "name count", "operator +",
        "number 2", "operator ==", "number 3", "operator AND", "operator NOT", "constant false",
      ])
  }

  @Test func anOptionAndItsValue() {
    #expect(parts("ADD --checksum=sha256:ab a b") == ["instruction ADD", "option --checksum="])
    #expect(
      parts("INPUT x --kind={width: 800}") == [
        "instruction INPUT", "option --kind=", "property width", "number 800",
      ])
  }

  @Test func quotedWordsAndTheirEscapes() {
    #expect(
      parts("ADD \"a \"\"b\"\" c\" d") == [
        "instruction ADD", "string \"a ", "escape \"\"", "string b", "escape \"\"",
        "string  c\"",
      ])
    #expect(parts("ADD a$$b c") == ["instruction ADD", "escape $$"])
  }

  @Test func aValueReadIntoAWord() {
    #expect(
      parts("ADD files/${const.n} x") == [
        "instruction ADD", "interpolationBegin ${", "valueNamespace const", "name n",
        "interpolationEnd }",
      ])
    #expect(
      parts("ADD \"${input.a}\" x") == [
        "instruction ADD", "string \"", "interpolationBegin ${", "valueNamespace input", "name a",
        "interpolationEnd }", "string \"",
      ])
  }

  /// docs/wrapp/syntax.md § "Words and quoting" - a `$` must start `${…}` or be `$$`.
  @Test func aLoneDollarIsInvalidOutsideACommand() {
    #expect(parts("ADD a$b c") == ["instruction ADD", "invalid $"])
    #expect(parts("RUN echo $HOME") == ["instruction RUN", "shellCommand echo $HOME"])
  }

  /// docs/wrapp/syntax.md § "A raw command"
  @Test func aRawCommandIsTheShellsWithWrappsValues() {
    #expect(
      parts("RUN --network echo ${const.x} $${HOME} | tee") == [
        "instruction RUN", "option --network", "shellCommand echo", "interpolationBegin ${",
        "valueNamespace const", "name x", "interpolationEnd }", "escape $$",
        "shellCommand {HOME} | tee",
      ])
    #expect(
      parts("RUN a \\\n  b") == [
        "instruction RUN", "shellCommand a", "lineContinuation \\", "shellCommand b",
      ])
    #expect(
      parts("RUN --detach server --port 1 AS srv") == [
        "instruction RUN", "option --detach", "shellCommand server --port 1", "asKeyword AS",
        "declaredName srv",
      ])
  }

  @Test func aCommentAndACommentLine() {
    #expect(parts("# one\nADD a b # two") == ["comment # one", "instruction ADD", "comment # two"])
    #expect(parts("IF x\nEND # done").suffix(2) == ["control END", "comment # done"])
    #expect(
      parts("RUN echo # the shell's") == ["instruction RUN", "shellCommand echo # the shell's"])
  }

  @Test func anExpressionContinuesWhileABracketIsOpen() {
    #expect(
      parts("CONST x = [\n  1, # one\n  \"a\"\n]") == [
        "instruction CONST", "assignment =", "number 1", "comment # one", "string \"a\"",
      ])
  }

  @Test func aNamespacedLookup() {
    #expect(
      parts("CONST x = wine::const.bin").suffix(3) == [
        "namespace wine", "valueNamespace const", "name bin",
      ])
  }

  @Test func aProgramsArgumentsArePlainWords() {
    #expect(parts("LAUNCH game --fullscreen = AS") == ["instruction LAUNCH"])
  }

  @Test func aReturnedStatementsKeywordAndOptions() {
    #expect(
      parts("RETURN --kind=text SIGNAL done\nEND").prefix(3) == [
        "instruction RETURN", "option --kind=", "instruction SIGNAL",
      ])
    #expect(
      parts("RETURN --kind=\"a b\" SIGNAL done\nEND").prefix(4) == [
        "instruction RETURN", "option --kind=", "string \"a b\"", "instruction SIGNAL",
      ])
  }

  /// docs/wrapp/syntax.md § "Lines"
  @Test func whatFollowsAnEndIsStillHighlighted() {
    #expect(
      parts("IF x\nEND \"a\" # done").suffix(3) == [
        "control END", "string \"a\"", "comment # done",
      ])
    #expect(parts("END # done") == ["control END", "comment # done"])
    #expect(
      parts("ELSE IF ${x}").prefix(3) == ["control ELSE", "control IF", "interpolationBegin ${"])
  }

  /// docs/wrapp/syntax.md § "Words and quoting" - a quote isn't continued onto the next
  /// line, so a ` \` inside one continues nothing.
  @Test func aQuoteLeftOpenBeforeAContinuationEndsTheStatement() {
    #expect(parts("RUN echo \"a \\\n  b\"") == ["instruction RUN", "shellCommand echo \"a \\"])
    #expect(parts("ADD \"a \\\n  b\" c") == ["instruction ADD", "string \"a \\"])
  }

  /// docs/wrapp/blocks-and-scope.md § "Body contexts" - a custom instruction named like an
  /// instruction of another context is the custom one where that one isn't taken.
  @Test func aCustomInstructionNamedLikeAnotherContextsIsReadAsTheCustomOne() throws {
    let text = "STAGE game\n  REGISTER INSTRUCTION try\n    PARAM file\n  END\n  TRY x\nEND"
    let stage = try #require(Highlighter.parse(text, file: "", as: .file).nodes.first)
    #expect(stage.body?.last?.keyword == "TRY")
    #expect(stage.body?.last?.body == nil)
    #expect(Highlighter.parse(text, file: "", as: .statement).nodes.first?.body?.last?.body != nil)
  }

  /// A statement as an event gives it: docs/swift-api.md § "Highlighting".
  @Test func aStatementAlone() {
    #expect(
      parts("IF ${input.edition} == \"standard\"", as: .statement) == [
        "instruction IF", "interpolationBegin ${", "valueNamespace input", "name edition",
        "interpolationEnd }", "operator ==", "string \"standard\"",
      ])
    #expect(parts("STAGE game", as: .statement) == ["instruction STAGE"])
    #expect(parts("CONST x = [", as: .statement) == ["instruction CONST", "assignment ="])
  }

  /// @see docs/wrapp/syntax.md § "Places in a file"
  @Test func aSpansColumnAndLengthCountScalars() {
    let spans = Highlighter.highlight("ADD e\u{301}🎮 /a # n\u{301}", as: .file)
    let comment = spans.first { $0.scope == .comment }
    #expect(comment?.column == 12)
    #expect(comment?.length == 4)
    #expect(parts("ADD \"e\u{301}\" ${x}").last == "interpolationEnd }")
  }

  @Test func spansNeverOverlapAndStayOnTheirLine() {
    let text = "RUN a \"${x\" \\\n  b\nCONST y = {\"a\": [1, ${var.z}]}\nADD \"open"
    let spans = Highlighter.highlight(text, as: .file)
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    for (one, next) in zip(spans, spans.dropFirst()) where one.line == next.line {
      #expect(one.column + one.length <= next.column)
    }
    for span in spans {
      #expect(span.column - 1 + span.length <= lines[span.line - 1].unicodeScalars.count)
    }
  }
}
