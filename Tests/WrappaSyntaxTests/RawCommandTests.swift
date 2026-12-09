import Testing
import WrappaSyntax

/// @see docs/wrappfile/syntax.md § "A raw command"
@Suite struct RawCommandTests {
  @Test func theCommandIsKeptAsWritten() {
    let parsed = node(#"RUN wine C:\setup\setup.exe /s  "a  b" 'c'"#)
    #expect(rawText(parsed) == #"wine C:\setup\setup.exe /s  "a  b" 'c'"#)
    #expect(parsed.raw?.location == location(1, 5))
    #expect(parsed.items.isEmpty)
  }

  @Test func optionsBeforeTheCommandAreOptions() {
    let parsed = node("RUN --network --mount=type=cache make --jobs=4")
    #expect(options(parsed).map(\.name) == ["network", "mount"])
    #expect(rawText(parsed) == "make --jobs=4")
  }

  @Test func aHashLaterInTheLineIsTheShells() {
    let parsed = node("RUN make   # builds it")
    #expect(rawText(parsed) == "make   # builds it")
    #expect(parsed.comment == nil)
    #expect(
      rawText(node("RUN echo '[Video] # set by wrappa' >> drift.ini"))
        == "echo '[Video] # set by wrappa' >> drift.ini")
  }

  @Test func aCommentLineIsStillAComment() {
    let tree = parse("# about it\nRUN make")
    #expect(tree.nodes.count == 1)
  }

  @Test func continuedLinesAreJoined() {
    let parsed = node("RUN wine C:\\setup\\setup.exe /s \\\n      /dir=\"C:\\Games\\Drift\"")
    #expect(rawText(parsed) == #"wine C:\setup\setup.exe /s /dir="C:\Games\Drift""#)
    #expect(parsed.lineRange == 1...2)
  }

  @Test func aContinuationInsideShellQuotesIsAnUnclosedQuote() {
    let tree = parse("RUN echo 'a \\\n  b\nADD c")
    #expect(tree.problems.map(\.check) == ["unclosed-quote"])
    #expect(tree.problems[0].location == location(1, 10))
    #expect(tree.nodes.map(\.keyword) == ["RUN", "ADD"])
  }

  @Test func anUnclosedValueSkipsTheLinesItContinuesOnto() {
    let tree = parse("RUN echo ${a \\\n  b \\\n  c\nADD d")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket"])
    #expect(tree.nodes.map(\.keyword) == ["RUN", "ADD"])
  }

  @Test func aValueStraightAfterABackslashIsAnError() {
    let tree = parse(#"RUN wine C:\Games\${x}"# + "\n" + #"RUN echo "\${y}" a\b ${z}"#)
    #expect(tree.problems.map(\.check) == ["escaped-value", "escaped-value"])
    #expect(tree.problems.map(\.location) == [location(1, 19), location(2, 12)])
    #expect(tree.problems[0].message.contains("'C:\\Games\\'"))
  }

  @Test func anEscapedBlankIsntABlank() {
    let parsed = node(#"START foo bar\ as x"#)
    #expect(parsed.asName == nil)
    #expect(rawText(parsed) == #"foo bar\ as x"#)
    #expect(rawText(node(#"RUN echo a\ "#)) == #"echo a\ "#)
  }

  @Test func dollarsAreTheWrappfilesFirst() {
    let parsed = node("RUN echo $HOME $$ $${HOME} a$")
    #expect(rawText(parsed) == "echo $HOME $ ${HOME} a$")
    #expect(parse("RUN echo $HOME").problems == [])
  }

  @Test func eachValueRecordsTheShellQuotesItsIn() {
    let parsed = node(
      #"RUN cp -R ${input.disc}/Data "${store.saves}/drift.ini" '${a}' "it's ${b}" \"${c}"#)
    #expect(
      rawText(parsed)
        == #"cp -R {input.disc|none}/Data "{store.saves|double}/drift.ini" '{a|single}' "it's {b|double}" \"{c|none}"#
    )
  }

  @Test func aBackslashEscapedQuoteDoesntOpenQuotes() {
    let parsed = node(#"RUN echo \' ${a} "x\"${b}" ${c}"#)
    #expect(rawText(parsed) == #"echo \' {a|none} "x\"{b|double}" {c|none}"#)
  }

  @Test func aValuesOwnQuotesDontChangeTheShells() {
    let parsed = node(#"RUN echo ${state.x == "'"} ${d}"#)
    #expect(rawText(parsed) == #"echo {state.x == "'"|none} {d|none}"#)
  }

  @Test func aRunTakesNoName() {
    let parsed = node("RUN say Save as draft")
    #expect(rawText(parsed) == "say Save as draft")
    #expect(parsed.asName == nil)
  }

  @Test func aStartsCommandEndsAtItsLastUnquotedAs() {
    let parsed = node("START say Save as draft")
    #expect(rawText(parsed) == "say Save")
    #expect(parsed.asName?.text == "draft")
    #expect(parsed.asName?.location == location(1, 19))
  }

  @Test func aStartsNameMayFollowAContinuation() {
    let parsed = node("START wineserver --foreground \\\n  AS wineserver")
    #expect(rawText(parsed) == "wineserver --foreground")
    #expect(parsed.asName?.text == "wineserver")
  }

  @Test func aQuotedAsDoesntEndAStartsCommand() {
    #expect(node(#"START say Save "as" draft"#).asName == nil)
    #expect(rawText(node(#"START say "Save as draft""#)) == #"say "Save as draft""#)
    #expect(node("START say 'Save as' draft").asName == nil)
  }

  @Test func onlyAnAsBeforeTheLastWordEndsAStartsCommand() {
    let parsed = node("START say as many as you like")
    #expect(parsed.asName == nil)
    #expect(rawText(parsed) == "say as many as you like")
    #expect(node("START AS x").asName == nil)
  }

  @Test func aStartsNameTakesNoCommentAfterIt() {
    let parsed = node("START wineserver AS wineserver # the server")
    #expect(parsed.asName == nil)
  }
}

/// @see docs/wrappfile/syntax.md § "A raw command"
@Suite struct ShellContextTests {
  @Test func aCommandSubstitutionIsUnquotedEvenInsideDoubleQuotes() {
    #expect(rawText(node(#"RUN echo "$(echo ${input.x})""#)) == #"echo "$(echo {input.x|none})""#)
    #expect(
      rawText(node(#"RUN echo "$(echo "${a}") ${b}" $((1 + ${c})) '$(${d})'"#))
        == #"echo "$(echo "{a|double}") {b|double}" $((1 + {c|none})) '$({d|single})'"#)
  }

  @Test func aValueInBackticksIsAnError() {
    let tree = parse(#"RUN echo "`echo ${input.x}`""#)
    #expect(tree.problems.map(\.check) == ["value-in-unsupported-quoting"])
    #expect(tree.problems[0].location == location(1, 17))
  }

  @Test func aValueInAShellCommentIsAnError() {
    let tree = parse("RUN echo hi # ${input.x}\nRUN echo a#${b}; #${c}")
    #expect(tree.problems.map(\.check) == ["value-in-comment", "value-in-comment"])
    #expect(tree.problems.map(\.location) == [location(1, 15), location(2, 19)])
  }

  @Test func aValueInAnsiCOrLocalizedQuotesIsAnError() {
    let tree = parse(#"RUN echo $'a ${input.x} b' $"${y}""#)
    #expect(
      tree.problems.map(\.check) == [
        "value-in-unsupported-quoting", "value-in-unsupported-quoting",
      ])
  }

  @Test func anEscapedDollarOpensNothing() {
    #expect(rawText(node(#"RUN echo \$'a' ${x}"#)) == #"echo \$'a' {x|none}"#)
  }

  @Test func aHeredocOnItsOneLineIsAnOrdinaryContext() {
    #expect(rawText(node("RUN cat <<EOF ${x}")) == "cat <<EOF {x|none}")
  }
}
