import Testing
import WrappaSyntax

/// @see docs/wrapp/syntax.md § "Options"
@Suite struct OptionTests {
  @Test func anOptionIsANameWithOrWithoutAValue() throws {
    let parsed = try node("STATE x --create --kind=object --name=\"a b\"")
    let found = options(parsed)
    #expect(found.map(\.name) == ["create", "kind", "name"])
    #expect(found[0].value == nil)
    #expect(found[0].location == location(1, 9))
    guard case .word(let kind)? = found[1].value, case .word(let name)? = found[2].value else {
      Issue.record("not words")
      return
    }
    #expect(kind.literal == "object")
    #expect(name.literal == "a b")
    #expect(name.text == "\"a b\"")
  }

  @Test func anOptionsValueMayReadAValue() throws {
    let found = options(try node("WINE::PREFIX --create=${param.create}"))
    guard case .word(let value)? = found[0].value else {
      Issue.record("not a word")
      return
    }
    #expect(value.pieces == [.value(Expression(text: "param.create", location: location(1, 25)))])
  }

  @Test func anEmptyValueIsEmptyText() throws {
    let found = options(try node("ADD --checksum= a"))
    guard case .word(let value)? = found[0].value else {
      Issue.record("not a word")
      return
    }
    #expect(value.literal == "")
  }

  @Test func aValueStartingWithABracketIsAnExpressionToItsMatch() throws {
    let parsed = try node(
      #"ALERT --buttons=["Try Again", "Quit"] --default={width: 800, height: 600} x"#)
    let found = options(parsed)
    #expect(
      found[0].value
        == .expression(Expression(text: #"["Try Again", "Quit"]"#, location: location(1, 17))))
    #expect(
      found[1].value
        == .expression(Expression(text: "{width: 800, height: 600}", location: location(1, 49))))
    #expect(words(parsed) == ["x"])
  }

  @Test func aBracketedValueMayContinueOntoTheNextLines() throws {
    let parsed = try node("RUN2 --mount={type: \"bind\",\n  source: \"a\"} x")
    #expect(
      options(parsed)[0].value
        == .expression(
          Expression(text: "{type: \"bind\",\n  source: \"a\"}", location: location(1, 14))))
    #expect(words(parsed) == ["x"])
    #expect(parsed.lineRange == 1...2)
  }

  @Test func optionsMayBeAnywhereAmongTheWords() throws {
    let parsed = try node("ADD a --x b --y")
    #expect(parsed.items.count == 4)
    #expect(words(parsed) == ["a", "b"])
    #expect(options(parsed).map(\.name) == ["x", "y"])
  }

  @Test func aQuotedDashDashOrALoneDashDashIsAWord() throws {
    let parsed = try node(#"ADD "--x" -- -y"#)
    #expect(options(parsed).isEmpty)
    #expect(words(parsed) == ["--x", "--", "-y"])
  }

  @Test func anUnclosedBracketInAValueIsReported() throws {
    let tree = parse("ADD --x=[1, 2")
    #expect(tree.problems.map(\.check) == ["unclosed-bracket"])
    #expect(tree.problems[0].location == location(1, 9))
  }

  @Test func aLaunchsProgramAndEverythingAfterItAreArguments() throws {
    let parsed = try node("LAUNCH --env=a ./game --windowed [1, 2] {x} = AS y # note")
    #expect(options(parsed).map(\.name) == ["env"])
    #expect(words(parsed) == ["./game", "--windowed", "[1,", "2]", "{x}", "=", "AS", "y"])
    #expect(parsed.assignment == nil)
    #expect(parsed.asName == nil)
    #expect(parsed.comment == "# note")
  }
}
