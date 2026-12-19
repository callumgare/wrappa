import Testing
import WrappaSyntax

/// A column counts Unicode scalars: `é` written as `e` and a combining acute accent is
/// two, one Character; an emoji is one, two UTF-16 code units.
///
/// @see docs/wrapp/syntax.md § "Places in a file"
@Suite struct PlacesTests {
  @Test func aWordsColumnCountsTheScalarsBeforeIt() throws {
    let parsed = try node("ADD e\u{301} 🎮 b")
    guard case .word(let emoji) = parsed.items[1], case .word(let last) = parsed.items[2] else {
      Issue.record("not words")
      return
    }
    #expect(emoji.location == location(1, 8))
    #expect(last.location == location(1, 10))
  }

  @Test func anExpressionsColumnCountsScalars() {
    let tree = parse("FOR e\u{301} IN [1]\nEND")
    #expect(tree.problems == [])
    #expect(tree.nodes.first?.expression?.location == location(1, 11))
  }

  @Test func aProblemsColumnCountsScalars() {
    let tree = parse("ADD e\u{301}🎮$x /a")
    #expect(tree.problems.map(\.check) == ["bad-dollar"])
    #expect(tree.problems.first?.location == location(1, 8))
  }

  @Test func aCombiningMarkAfterAQuoteIsInTheQuote() throws {
    let parsed = try node("ADD \"\u{301}a b\" c")
    #expect(words(parsed) == ["\u{301}a b", "c"])
  }

  @Test func aCombiningMarkAfterABlankStartsAWord() throws {
    let parsed = try node("ADD a \u{301}b")
    #expect(words(parsed) == ["a", "\u{301}b"])
    guard case .word(let second) = parsed.items[1] else {
      Issue.record("not a word")
      return
    }
    #expect(second.location == location(1, 7))
  }

  @Test func aCombiningMarkAfterADollarIsntAValue() {
    #expect(parse("ADD $\u{301} /a").problems.map(\.check) == ["bad-dollar"])
  }

  @Test func aCombiningMarkInAValueIsPartOfItsExpression() throws {
    let parsed = try node("ADD ${\u{301}x} /a")
    guard case .word(let word) = parsed.items[0] else {
      Issue.record("not a word")
      return
    }
    #expect(word.pieces == [.value(Expression(text: "\u{301}x", location: location(1, 7)))])
  }
}
