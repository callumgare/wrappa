import Testing
import WrappaSyntax

/// @see docs/wrapp/syntax.md § "A raw command"
@Suite struct RawCommandTests {
  @Test func theCommandIsKeptAsWritten() throws {
    let parsed = try node(#"RUN wine C:\setup\setup.exe /s  "a  b" 'c'"#)
    #expect(rawText(parsed) == #"wine C:\setup\setup.exe /s  "a  b" 'c'"#)
    #expect(parsed.raw?.location == location(1, 5))
    #expect(parsed.items.isEmpty)
  }

  @Test func optionsBeforeTheCommandAreOptions() throws {
    let parsed = try node("RUN --network --uses=wine make --jobs=4")
    #expect(options(parsed).map(\.name) == ["network", "uses"])
    #expect(rawText(parsed) == "make --jobs=4")
  }

  @Test func aHashLaterInTheLineIsTheShells() throws {
    let parsed = try node("RUN make   # builds it")
    #expect(rawText(parsed) == "make   # builds it")
    #expect(parsed.comment == nil)
    #expect(
      rawText(try node("RUN echo '[Video] # set by wrappa' >> drift.ini"))
        == "echo '[Video] # set by wrappa' >> drift.ini")
  }

  @Test func aCommentLineIsStillAComment() throws {
    let tree = parse("# about it\nRUN make")
    #expect(tree.nodes.count == 1)
  }

  @Test func continuedLinesAreJoined() throws {
    let parsed = try node("RUN wine C:\\setup\\setup.exe /s \\\n      /dir=\"C:\\Games\\Drift\"")
    #expect(rawText(parsed) == #"wine C:\setup\setup.exe /s /dir="C:\Games\Drift""#)
    #expect(parsed.lineRange == 1...2)
  }

  @Test func aContinuationInsideShellQuotesIsAnUnclosedQuote() throws {
    let tree = parse("RUN echo 'a \\\n  b\nADD c")
    #expect(tree.problems.map(\.check) == ["unclosed-quote"])
    #expect(tree.problems[0].location == location(1, 10))
    #expect(tree.nodes.map(\.keyword) == ["RUN", "ADD"])
  }

  @Test func anUnclosedValueSkipsTheLinesItContinuesOnto() throws {
    let tree = parse("RUN echo ${a \\\n  b \\\n  c\nADD d")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket"])
    #expect(tree.nodes.map(\.keyword) == ["RUN", "ADD"])
  }

  @Test func aValueStraightAfterABackslashIsAnError() throws {
    let tree = parse(#"RUN wine C:\Games\${x}"# + "\n" + #"RUN echo "\${y}" a\b ${z}"#)
    #expect(tree.problems.map(\.check) == ["escaped-value", "escaped-value"])
    #expect(tree.problems.map(\.location) == [location(1, 19), location(2, 12)])
    #expect(tree.problems[0].message.contains("'C:\\Games\\'"))
  }

  @Test func anEscapedBlankIsntABlank() throws {
    let parsed = try node(#"RUN --detach foo bar\ as x"#)
    #expect(parsed.asName == nil)
    #expect(rawText(parsed) == #"foo bar\ as x"#)
    #expect(rawText(try node(#"RUN echo a\ "#)) == #"echo a\ "#)
  }

  @Test func dollarsAreTheWapFilesFirst() throws {
    let parsed = try node("RUN echo $HOME $$ $${HOME} a$")
    #expect(rawText(parsed) == "echo $HOME $ ${HOME} a$")
    #expect(parse("RUN echo $HOME").problems == [])
  }

  @Test func eachValueRecordsTheShellQuotesItsIn() throws {
    let parsed = try node(
      #"RUN cp -R ${input.disc}/Data "${store.saves}/drift.ini" '${a}' "it's ${b}" \"${c}"#)
    #expect(
      rawText(parsed)
        == #"cp -R {input.disc|none}/Data "{store.saves|double}/drift.ini" '{a|single}' "it's {b|double}" \"{c|none}"#
    )
  }

  @Test func aBackslashEscapedQuoteDoesntOpenQuotes() throws {
    let parsed = try node(#"RUN echo \' ${a} "x\"${b}" ${c}"#)
    #expect(rawText(parsed) == #"echo \' {a|none} "x\"{b|double}" {c|none}"#)
  }

  @Test func aValuesOwnQuotesDontChangeTheShells() throws {
    let parsed = try node(#"RUN echo ${var.x == "'"} ${d}"#)
    #expect(rawText(parsed) == #"echo {var.x == "'"|none} {d|none}"#)
  }

  @Test func aRunWithoutDetachTakesNoName() throws {
    let parsed = try node("RUN say Save as draft")
    #expect(rawText(parsed) == "say Save as draft")
    #expect(parsed.asName == nil)
  }

  @Test func aDetachedRunsCommandEndsAtItsLastUnquotedAs() throws {
    let parsed = try node("RUN --detach say Save as draft")
    #expect(rawText(parsed) == "say Save")
    #expect(parsed.asName?.text == "draft")
    #expect(parsed.asName?.location == location(1, 26))
  }

  @Test func aDetachedRunsNameMayFollowAContinuation() throws {
    let parsed = try node("RUN --detach wineserver --foreground \\\n  AS wineserver")
    #expect(rawText(parsed) == "wineserver --foreground")
    #expect(parsed.asName?.text == "wineserver")
  }

  @Test func aQuotedAsDoesntEndADetachedRunsCommand() throws {
    #expect(try node(#"RUN --detach say Save "as" draft"#).asName == nil)
    #expect(rawText(try node(#"RUN --detach say "Save as draft""#)) == #"say "Save as draft""#)
    #expect(try node("RUN --detach say 'Save as' draft").asName == nil)
  }

  @Test func onlyAnAsBeforeTheLastWordEndsADetachedRunsCommand() throws {
    let parsed = try node("RUN --detach say as many as you like")
    #expect(parsed.asName == nil)
    #expect(rawText(parsed) == "say as many as you like")
  }

  @Test func aDetachedRunsNameTakesNoCommentAfterIt() throws {
    let parsed = try node("RUN --detach wineserver AS wineserver # the server")
    #expect(parsed.asName == nil)
  }
}

/// @see docs/wrapp/syntax.md § "A raw command"
@Suite struct ShellContextTests {
  @Test func aCommandSubstitutionIsUnquotedEvenInsideDoubleQuotes() throws {
    #expect(
      rawText(try node(#"RUN echo "$(echo ${input.x})""#)) == #"echo "$(echo {input.x|none})""#)
    #expect(
      rawText(try node(#"RUN echo "$(echo "${a}") ${b}" $((1 + ${c})) '$(${d})'"#))
        == #"echo "$(echo "{a|double}") {b|double}" $((1 + {c|arithmetic})) '$({d|single})'"#)
  }

  @Test func aValueInBackticksIsAnError() throws {
    let tree = parse(#"RUN echo "`echo ${input.x}`""#)
    #expect(tree.problems.map(\.check) == ["value-in-unsupported-quoting"])
    #expect(tree.problems[0].location == location(1, 17))
  }

  @Test func aValueInAShellCommentIsAnError() throws {
    let tree = parse("RUN echo hi # ${input.x}\nRUN echo a#${b}; #${c}")
    #expect(tree.problems.map(\.check) == ["value-in-comment", "value-in-comment"])
    #expect(tree.problems.map(\.location) == [location(1, 15), location(2, 19)])
  }

  @Test func aValueInAnsiCOrLocalizedQuotesIsAnError() throws {
    let tree = parse(#"RUN echo $'a ${input.x} b' $"${y}""#)
    #expect(
      tree.problems.map(\.check) == [
        "value-in-unsupported-quoting", "value-in-unsupported-quoting",
      ])
  }

  @Test func anEscapedDollarOpensNothing() throws {
    #expect(rawText(try node(#"RUN echo \$'a' ${x}"#)) == #"echo \$'a' {x|none}"#)
  }

  @Test func aHeredocOnItsOneLineIsAnOrdinaryContext() throws {
    #expect(rawText(try node("RUN cat <<EOF ${x}")) == "cat <<EOF {x|none}")
  }
}
