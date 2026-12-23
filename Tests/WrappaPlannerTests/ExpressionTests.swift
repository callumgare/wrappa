import Testing
import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

@testable import WrappaPlanner

private let start = WrappaSyntax.SourceLocation(file: "app.wap", line: 1, column: 1)

/// An environment of fixed values, by `namespace.name`; a name in `reached` is known only
/// when reached.
private final class Values: ValueEnvironment {
  var values: [String: JSONValue]
  var reached: Set<String>

  init(_ values: [String: JSONValue] = [:], reached: Set<String> = []) {
    self.values = values
    self.reached = reached
  }

  func read(_ lookup: Lookup, at location: WrappaSyntax.SourceLocation) throws(Problem) -> Evaluated
  {
    if reached.contains(lookup.base) { return .reached(["read": .string(lookup.base)]) }
    guard let value = values[lookup.base] else {
      throw Problem(check: "undeclared-name", message: lookup.base, location: location)
    }
    return .value(value)
  }
}

private func parse(_ text: String) throws(Problem) -> ValueExpression {
  try ExpressionParser.parse(Expression(text: text, location: start)).0
}

/// What an expression works out to, or the check that refused it.
private func value(_ text: String, _ values: [String: JSONValue] = [:]) -> JSONValue? {
  do {
    guard case .value(let value) = try Evaluator(Values(values)).evaluate(try parse(text)) else {
      return nil
    }
    return value
  } catch {
    return .string("error: \(error.check)")
  }
}

private func failure(_ text: String, _ values: [String: JSONValue] = [:]) -> String? {
  value(text, values)?.stringValue.flatMap {
    $0.hasPrefix("error: ") ? String($0.dropFirst(7)) : nil
  }
}

/// @see docs/wrapp/value-expressions.md § "Expressions"
@Suite struct ExpressionGrammarTests {
  @Test func productsBindTighterThanSumsLeftToRight() {
    #expect(value("1 + 2 * 3") == 7)
    #expect(value("(1 + 2) * 3") == 9)
    #expect(value("10 - 4 - 3") == 3)
    #expect(value("2 * 6 / 3 % 3") == 1)
    #expect(value("-2 + 5") == 3)
    #expect(value("- -2") == 2)
  }

  @Test func notBindsTighterThanAndAndAndThanOr() {
    #expect(value("true OR false AND false") == true)
    #expect(value("NOT false AND false") == false)
    #expect(value("NOT 1 == 2") == true)
    #expect(value("1 + 1 == 2 AND 2 < 3") == true)
  }

  /// @see docs/wrapp/syntax.md § "Case" - operators, true, false and null in any case
  @Test func operatorsAndLiteralsAreReadInAnyCase() {
    #expect(value("\"x\" in [\"x\"]") == true)
    #expect(value("not (True and FALSE)") == true)
    #expect(value("Null == null") == true)
    #expect(value("[1] Has 1") == true)
  }

  @Test func listsAndObjectsExtendJSON() {
    #expect(value("[1, \"a\", true, null,]") == [1, "a", true, .null])
    #expect(
      value("{bar: 4, \"two words\": [], taffy-sort: {url: \"u\"},}")
        == ["bar": 4, "two words": [], "taffy-sort": ["url": "u"]])
    #expect(value("{bar: state.x}", ["state.x": 3]) == ["bar": 3])
    #expect(value("[\n  1,\n  2,\n]") == [1, 2])
  }

  /// @see docs/wrapp/syntax.md § "After `=`" - `""` is a quote, `\` is ordinary
  @Test func quotedTextHasOnlyItsQuoteAndValues() {
    #expect(value(#""say ""hi""""#) == #"say "hi""#)
    #expect(value(#""C:\Games\""#) == #"C:\Games\"#)
    #expect(value(#""line\n""#) == #"line\n"#)
    #expect(value(#""$$5""#) == "$5")
    #expect(value(#""${state.n} of 3""#, ["state.n": 2]) == "2 of 3")
    #expect(value(#""${const.t + "!"}""#, ["const.t": "a"]) == "a!")
  }

  @Test func lookupsReadThroughNamespacesFieldsAndBrackets() throws {
    let patches: JSONValue = ["taffy-sort": ["url": "t"], "wide": ["url": "w"]]
    #expect(value("const.patches[\"taffy-sort\"].url", ["const.patches": patches]) == "t")
    #expect(value("const.p[const.id].url", ["const.p": patches, "const.id": "wide"]) == "w")
    #expect(value("const.sizes[1]", ["const.sizes": [640, 800]]) == 800)
    #expect(value("${const.n}", ["const.n": 1]) == 1)
    guard case .lookup(let lookup) = try parse("wine::const.bin.path").form else {
      Issue.record("not a lookup")
      return
    }
    #expect(lookup.modules == ["wine"])
    #expect(lookup.namespace == "const")
    #expect(lookup.name == "bin")
    #expect(lookup.path == [.field("path")])
  }

  /// A `-` between two names is part of a name without spaces, and lint warns.
  @Test func namesKeepTheirDashes() throws {
    #expect(value("state.total - state.done", ["state.total": 5, "state.done": 2]) == 3)
    #expect(value("state.running-jobs", ["state.running-jobs": 2]) == 2)
    let (_, warnings) = try ExpressionParser.parse(
      Expression(text: "state.total-state.done", location: start))
    #expect(warnings.map(\.check) == ["dash-between-names"])
    let (_, none) = try ExpressionParser.parse(
      Expression(text: "state.running-jobs", location: start))
    #expect(none.isEmpty)
  }

  @Test func whatDoesntParseIsReported() {
    #expect(failure("1 +") == "bad-expression")
    #expect(failure("a = 1") == "undeclared-name")
    #expect(failure("const.a = 1") == "bad-expression")
    #expect(failure("1 == 2 == 3") == "bad-expression")
    #expect(failure("[1, 2") == "bad-expression")
    #expect(failure("{a 1}") == "bad-expression")
    #expect(failure("{a: 1, a: 2}") == "bad-expression")
    #expect(failure("\"open") == "unclosed-quote")
    #expect(failure("\"a $ b\"") == "bad-dollar")
    #expect(failure("$x") == "bad-dollar")
    #expect(failure("#{x}") == "bad-expression")
  }

  /// @see docs/wrapp/syntax.md § "After `=`" - lint points at a `\"` in an expression
  @Test func aBackslashQuoteIsPointedAt() {
    #expect(failure(#""say \"hi\"""#) == "escaped-quote")
  }

  /// @see docs/wrapp/syntax.md § "Places in a file"
  @Test func aProblemsColumnCountsScalars() {
    do {
      _ = try parse("\"e\u{301}🎮\" + ~")
      Issue.record("parsed")
    } catch {
      #expect(error.check == "bad-expression")
      #expect(error.location?.column == 9)
    }
  }

  @Test func aProblemIsWhereItsTokenIs() {
    do {
      _ = try parse("[\n  1,\n  2 +,\n]")
      Issue.record("parsed")
    } catch {
      #expect(error.location?.line == 3)
    }
  }
}

/// @see docs/wrapp/value-expressions.md § "Expressions"
@Suite struct OperatorTests {
  /// @see docs/wrapp/types.md § "Values" - comparison is by value
  @Test func comparisonIsByValue() {
    #expect(value("\"0\" == 0") == false)
    #expect(value("1 != 2") == true)
    #expect(value("{a: [1]} == {a: [1]}") == true)
    #expect(value("2 < 10") == true)
    #expect(value("3 <= 3") == true)
    #expect(value("3 > 3") == false)
    #expect(value("3 >= 3") == true)
    #expect(failure("\"a\" < \"b\"") == "wrong-operand")
  }

  @Test func inAndHas() {
    #expect(value("\"b\" IN [\"a\", \"b\"]") == true)
    #expect(value("\"k\" IN {k: 1}") == true)
    #expect(value("\"z\" IN {k: 1}") == false)
    #expect(value("\"abcd\" HAS \"bc\"") == true)
    #expect(value("[1, 2] HAS 3") == false)
    #expect(failure("1 IN 2") == "wrong-operand")
    #expect(failure("1 HAS 1") == "wrong-operand")
  }

  /// @see docs/wrapp/types.md § "Values" - nothing is converted
  @Test func plusAddsOrJoinsNeverMixing() {
    #expect(value("1 + 2") == 3)
    #expect(value("\"Dri\" + \"ft\"") == "Drift")
    #expect(value("[1] + [2, 3]") == [1, 2, 3])
    #expect(failure("1 + \"a\"") == "wrong-operand")
    #expect(failure("[1] + 1") == "wrong-operand")
  }

  @Test func arithmeticTakesNumbersOnly() {
    #expect(value("7 / 2") == 3.5)
    #expect(value("7 % 4") == 3)
    #expect(value("2 * 3") == 6)
    #expect(failure("\"a\" * 2") == "wrong-operand")
    #expect(failure("-\"a\"") == "wrong-operand")
    #expect(failure("1 / 0") == "divide-by-zero")
    #expect(failure("1 % 0") == "divide-by-zero")
  }

  @Test func logicTakesBooleans() {
    #expect(failure("1 AND true") == "wrong-operand")
    #expect(failure("NOT 1") == "wrong-operand")
  }

  /// @see docs/wrapp/value-expressions.md § "Values" - a key that isn't there, or a
  /// position past the list's end, is an error
  @Test func aMissingKeyOrPositionIsAnError() {
    #expect(failure("const.o.b", ["const.o": ["a": 1]]) == "missing-key")
    #expect(failure("const.l[2]", ["const.l": [1, 2]]) == "missing-key")
    #expect(failure("const.l[0.5]", ["const.l": [1, 2]]) == "wrong-operand")
    #expect(failure("const.n.x", ["const.n": 1]) == "wrong-operand")
  }

  /// @see docs/wrapp/value-expressions.md § "Value expressions" - reading something
  /// undeclared is an error, in any branch
  @Test func everyOperandIsWorkedOut() {
    #expect(failure("false AND const.nothing") == "undeclared-name")
  }
}

/// @see docs/building/planning.md § "A launch's nodes" - a value known only when reached is
/// tagged
@Suite struct ReachedValueTests {
  private func tagged(_ text: String, _ values: [String: JSONValue] = [:]) throws -> JSONValue? {
    let environment = Values(values, reached: ["state.mode", "signal.progress"])
    guard case .reached(let json) = try Evaluator(environment).evaluate(try parse(text)) else {
      return nil
    }
    return json
  }

  @Test func aReadKnownWhenReachedStaysAnExpression() throws {
    #expect(try tagged("state.mode") == ["read": "state.mode"])
    #expect(try tagged("signal.progress.done") == ["read": "signal.progress.done"])
    #expect(
      try tagged("state.mode == \"a\"")
        == ["op": "==", "args": [["read": "state.mode"], ["value": "a"]]])
    #expect(
      try tagged("NOT state.mode") == ["op": "NOT", "args": [["read": "state.mode"]]])
    #expect(
      try tagged("\"Resources/${state.mode}/x\"")
        == ["text": ["Resources/", ["read": "state.mode"], "/x"]])
    #expect(
      try tagged("[state.mode, 1]") == ["list": [["read": "state.mode"], ["value": 1]]])
    #expect(
      try tagged("state.mode[const.k]", ["const.k": "a"])
        == ["index": ["read": "state.mode"], "key": ["value": "a"]])
  }

  @Test func anObjectKeepsItsKeys() throws {
    #expect(
      try tagged("{\"a\": state.mode, \"b\": 1}")
        == ["object": ["a": ["read": "state.mode"], "b": ["value": 1]]])
  }

  @Test func whatsKnownIsWorkedOutBesideIt() throws {
    #expect(
      try tagged("state.mode == 1 + 2")
        == ["op": "==", "args": [["read": "state.mode"], ["value": 3]]])
  }
}

/// @see docs/wrapp/types.md § "A value in a word"
@Suite struct TextOfValueTests {
  @Test func scalarsAreWrittenAsJSONWritesThem() throws {
    #expect(try Evaluator.text(of: 4, at: start) == "4")
    #expect(try Evaluator.text(of: 3.5, at: start) == "3.5")
    #expect(try Evaluator.text(of: false, at: start) == "false")
    #expect(try Evaluator.text(of: .null, at: start) == "null")
    #expect(try Evaluator.text(of: "a b", at: start) == "a b")
  }

  @Test func aListOrObjectHasNoText() {
    #expect(throws: Problem.self) { try Evaluator.text(of: [1], at: start) }
    #expect(throws: Problem.self) { try Evaluator.text(of: ["a": 1], at: start) }
  }
}

/// A value known only when reached, worked out by the launcher (or a build's signals) with
/// `TaggedValues`, comes to what planning works out when it's known.
///
/// @see docs/execution-model.md § "When a value is known"
@Suite struct BothEvaluatorsAgreeTests {
  static let reads: [String: JSONValue] = [
    "state.n": 3, "state.mode": "fast", "state.list": ["a", "b", "c"],
    "state.on": true, "state.object": ["k": 2], "platform.arch": "arm64",
  ]

  static let expressions = [
    "state.n + 1", "state.n * 2 - 1", "state.n / 2", "state.n % 2", "-state.n",
    "state.n > 2 AND state.on", "NOT state.on OR state.n == 3", "state.mode != \"slow\"",
    "\"b\" IN state.list", "state.list HAS \"z\"", "state.mode HAS \"as\"",
    "\"k\" IN state.object", "state.list[1]", "state.object.k", "state.object[\"k\"] + 1",
    "\"${platform.arch}-${state.n}\"", "[state.n, state.mode]", "{\"x\": state.n}",
    "state.list + [\"d\"]", "state.mode + \"er\"",
  ]

  static let failing = [
    "state.n + state.mode", "state.list[7]", "state.object.missing", "state.n / 0",
    "NOT state.n", "\"${state.list}\"",
  ]

  @Test(arguments: expressions + failing)
  func whatsReachedComesToWhatsPlanned(_ text: String) throws {
    let expression = try parse(text)
    let planned: Outcome
    do {
      guard case .value(let value) = try Evaluator(Values(Self.reads)).evaluate(expression)
      else {
        Issue.record("\(text) isn't known when every read is")
        return
      }
      planned = .value(value)
    } catch {
      planned = .failure(error.check)
    }
    let environment = Values([:], reached: Set(Self.reads.keys))
    guard case .reached(let tagged) = try Evaluator(environment).evaluate(expression) else {
      Issue.record("\(text) isn't an expression when its reads are known only when reached")
      return
    }
    let reached: Outcome
    do {
      reached = .value(try TaggedValues.evaluate(tagged, at: start.plan) { Self.reads[$0] })
    } catch {
      reached = .failure(error.check)
    }
    #expect(reached == planned, "\(text): \(tagged)")
  }
}

/// What an expression came to: a value, or the check that refused it.
private enum Outcome: Equatable {
  case value(JSONValue)
  case failure(String)
}
