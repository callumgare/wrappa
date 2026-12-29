import Foundation
import Testing
import WrappaSyntax
import WrappaTestSupport

@testable import WrappaPlanner

/// The TextMate grammar's lists of keywords, which its patterns are built from, are the
/// language's own, so it reads each statement's rest as the parser does: a command, an
/// expression, or a program's arguments; and as far as its `THEN`, where it takes one.
///
/// @see docs/language-support.md § "The grammar"
@Suite struct GrammarAgreementTests {
  /// The lists, as the grammar's JSON keeps them (`x-wrapp-keywords`).
  static func grammarLists() throws -> [String: [String]] {
    let url = Repo.root.appending(path: "editors/grammar/wrapp.tmLanguage.json")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    let lists = json?["x-wrapp-keywords"] as? [String: [String]]
    return try #require(lists)
  }

  /// The language's own, in upper case: its keywords of one word and of several, which a
  /// `RETURN` may name, and each keyword with a form whose rest is of a kind.
  static func languageLists() -> [String: [String]] {
    var lists: [String: Set<String>] = [:]
    for keyword in KeywordTable.all {
      lists[keyword.words.count > 1 ? "multiWord" : "keywords", default: []].insert(keyword.name)
      for form in keyword.forms {
        let shape = form.shape(keywordWords: keyword.words.count)
        switch shape.rest {
        case .raw:
          lists["raw", default: []].insert(keyword.name)
          if let option = shape.asNamesRawWith {
            lists["asNamesRawWith", default: []].insert(option)
          }
        case .expression where shape.wordsBeforeRest == 0:
          lists["expression", default: []].insert(keyword.name)
        case .expression:
          lists["expressionAfterWords", default: []].insert(keyword.name)
        case .arguments: lists["arguments", default: []].insert(keyword.name)
        case .words: break
        }
        if form.takesThen {
          lists[shape.rest == .expression ? "thenAfterExpression" : "thenAfterWords", default: []]
            .insert(keyword.name)
        }
        for closing in shape.closings {
          let name = closing.words.joined(separator: " ")
          lists[closing.rest == .expression ? "closingExpression" : "closing", default: []]
            .insert(name)
        }
      }
    }
    return lists.mapValues { $0.sorted() }
  }

  @Test func itsKeywordListsAreTheLanguages() throws {
    let grammar = try Self.grammarLists()
    let language = Self.languageLists()
    for (name, keywords) in language {
      #expect(grammar[name] == keywords, "x-wrapp-keywords.\(name) should be \(keywords)")
    }
    #expect(Set(grammar.keys) == Set(language.keys))
  }

  /// `FOR <name> IN <list>`: the one form whose expression follows words, which the
  /// grammar writes as a pattern of its own.
  @Test func onlyForsExpressionFollowsWords() {
    let forms = KeywordTable.all.flatMap { keyword in
      keyword.forms.map { ($0.shape(keywordWords: keyword.words.count), keyword.name) }
    }
    let after = forms.filter { $0.0.rest == .expression && $0.0.wordsBeforeRest > 0 }
    #expect(after.map(\.1) == ["FOR"])
    #expect(after.map(\.0.wordsBeforeRest) == [2])
  }
}
