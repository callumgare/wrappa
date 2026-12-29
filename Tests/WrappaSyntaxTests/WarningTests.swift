import Testing
import WrappaSyntax

/// What the parser warns about: lines that read as written, but may not be what was meant.
///
/// @see docs/cli/lint.md § "What it checks"
@Suite struct WarningTests {
  /// @see docs/wrapp/syntax.md § "Words and quoting"
  @Test func aBackslashEndingAWordWarns() throws {
    let tree = parse(#"ADD setup.exe C:\Games\Drift\"#)
    #expect(tree.problems == [])
    #expect(tree.warnings.map(\.check) == ["backslash-ends-word"])
    #expect(tree.warnings.first?.location == location(1, 15))
    #expect(parse("ADD setup.exe \\\n  C:\\Games").warnings == [])
    #expect(parse(#"ADD a "C:\Games\""#).warnings == [])
  }

  /// @see docs/wrapp/syntax.md § "A raw command"
  @Test func aLowerCaseAsEndingARawCommandWarns() throws {
    let tree = parse("RUN --detach say Save as draft")
    #expect(tree.nodes.first?.asName?.text == "draft")
    #expect(tree.warnings.map(\.check) == ["lowercase-as"])
    #expect(tree.warnings.first?.location == location(1, 23))
    #expect(parse("RUN --detach sleep 5 AS sleeper").warnings == [])
    #expect(parse("RUN say Save as draft").warnings == [])
  }
}

/// @see docs/wrapp/blocks-and-scope.md § "Plain blocks"
@Suite struct ClosingLineTests {
  @Test func elseIfAfterATryClosesNothing() throws {
    let tree = parse("TRY\n  ADD a\nELSE IF x\n  ADD b\nEND")
    #expect(tree.problems.map(\.check) == ["unexpected-end"])
    #expect(tree.problems.first?.location == location(3, 1))
    #expect(tree.problems.first?.message.contains("ELSE IF") == true)
    #expect(tree.nodes.first?.branches == [])
  }

  @Test func elseClosesATrysBranch() throws {
    let tree = parse("TRY\n  ADD a\nELSE\n  ADD b\nEND")
    #expect(tree.problems == [])
    #expect(tree.nodes.first?.branches.map(\.keyword) == ["ELSE"])
  }
}

/// @see docs/wrapp/syntax.md § "After `=`" - a FOR's list is an expression
@Test func aForsNameAndInComeBeforeItsList() throws {
  let tree = parse("FOR size IN [640, 800]\nEND")
  #expect(tree.problems == [])
  let node = try #require(tree.nodes[safe: 0])
  #expect(words(node) == ["size", "IN"])
  #expect(node.expression?.text == "[640, 800]")
}
