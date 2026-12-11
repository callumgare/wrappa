import Testing
import WrappaExtensionKit

@testable import WrappaPlanner

/// @see docs/wrappfile/types.md § "Kinds"
@Suite struct KindNameTests {
  @Test func aKindNamesItsSchema() {
    #expect(Kinds.named("text") == .schema(.text))
    #expect(Kinds.named("bool") == .schema(.bool))
    #expect(Kinds.named("list") == .schema(Schema(json: ["type": "array"])))
    #expect(Kinds.named("any") == .schema(.any))
    #expect(Kinds.named("url") == .schema(.text(.url)))
    #expect(Kinds.named("process") == .schema(.handle(.process)))
    #expect(Kinds.named("wine::session") == .module("wine::session"))
    #expect(Kinds.named("string") == .unknown)
  }
}

/// @see docs/wrappfile/types.md § "A value in a word"
@Suite struct WordReadingTests {
  @Test func aWordIsReadByItsSlotsKind() {
    #expect(Kinds.read("8123", as: .number) == 8123)
    #expect(Kinds.read("8123", as: .text) == "8123")
    #expect(Kinds.read("8123", as: .text(.duration)) == "8123")
    #expect(Kinds.read("hello", as: .any) == "hello")
    #expect(Kinds.read("[1]", as: .any) == [1])
    // Not JSON, for a number: text, which the kind then refuses.
    #expect(Kinds.read("eighty", as: .number) == "eighty")
  }
}

/// @see docs/wrappfile/types.md § "A state's or constant's kind"
@Suite struct InferredKindTests {
  @Test func aValueGivesItsKind() {
    #expect(Kinds.inferred(from: 0) == .number)
    #expect(Kinds.inferred(from: "a") == .text)
    #expect(Kinds.inferred(from: [640, 800]) == .list(of: .number))
  }

  @Test func anObjectTakesExactlyItsFields() throws {
    let window = try #require(Kinds.inferred(from: ["width": 800, "height": 600]))
    #expect(window.problem(with: ["width": 900, "height": 700]) == nil)
    #expect(window.problem(with: ["widht": 900, "height": 600]) != nil)
    #expect(window.problem(with: ["width": 900, "height": 600, "depth": 1]) != nil)
    #expect(window.problem(with: ["width": "wide", "height": 600]) != nil)
  }

  @Test func nullAnEmptyListAndMixedItemsSayNothing() {
    #expect(Kinds.inferred(from: .null) == nil)
    #expect(Kinds.inferred(from: []) == nil)
    #expect(Kinds.inferred(from: [1, "a"]) == nil)
    #expect(Kinds.inferred(from: ["a": .null]) == nil)
  }
}

/// @see docs/wrappfile/types.md § "The JSON form"
@Suite struct SchemaCheckTests {
  @Test func boundsAreANumbersOrAListsLength() {
    let size = Schema.number.with("minimum", 1).with("maximum", 5)
    #expect(size.problem(with: 5) == nil)
    #expect(size.problem(with: 6) != nil)
    #expect(size.problem(with: 0) != nil)
    let few = Schema.list(of: .text).with("minItems", 2).with("maxItems", 3)
    #expect(few.problem(with: ["a", "b"]) == nil)
    #expect(few.problem(with: ["a"]) != nil)
    #expect(few.problem(with: ["a", "b", "c", "d"]) != nil)
  }

  @Test func anIntegerHasNoFraction() {
    #expect(Schema.integer.problem(with: 640) == nil)
    #expect(Schema.integer.problem(with: 640.5) != nil)
  }

  /// @see docs/wrappfile/types.md § "A state's or constant's kind" - a type list only
  /// ever adds null
  @Test func nullIsAdmittedOnlyByATypeList() {
    #expect(Schema.text.problem(with: .null) != nil)
    #expect(Schema.text.admittingNull().problem(with: .null) == nil)
    #expect(Schema.text.admittingNull().problem(with: "a") == nil)
    #expect(Schema.text.admittingNull().problem(with: 1) != nil)
    #expect(Schema.text.admittingNull().type == "string")
    #expect(Schema.kindName(of: Schema.text.admittingNull()) == "text or null")
  }

  @Test func aMapTakesOneKindOfValue() {
    let map = Schema.object.with("additionalProperties", Schema.number.json)
    #expect(map.problem(with: ["a": 1, "b": 2]) == nil)
    #expect(map.problem(with: ["a": "x"]) != nil)
  }

  /// The subset is strict: a keyword wrappa doesn't support is an error, naming it.
  @Test func anUnsupportedKeywordIsAnError() {
    #expect(Schema(json: ["type": "string", "oneOf": []]).unsupportedKeyword == "oneOf")
    #expect(Schema.list(of: Schema(json: ["if": [:]])).unsupportedKeyword == "if")
    #expect(Schema(json: ["type": "string", "minLength": 1]).problem(with: "a") != nil)
    #expect(Schema.text.pattern("^a").oneOf(["a"]).unsupportedKeyword == nil)
  }
}

/// @see docs/wrappfile/types.md § "The JSON form" - a module's kinds are under the schema's $defs, and a slot of one is a $ref into them
@Suite struct KindReferenceTests {
  let session: JSONValue = [
    "type": "object",
    "properties": [
      "prefix": ["type": "string"],
      "drives": ["type": "array", "items": ["$ref": "#/$defs/drive"], "default": []],
    ],
    "required": ["prefix"], "additionalProperties": false,
  ]
  let drive: JSONValue = [
    "type": "object",
    "properties": ["letter": ["type": "string"], "label": ["type": "string", "default": "C"]],
    "required": ["letter"], "additionalProperties": false,
  ]

  var schema: Schema {
    Schema(json: ["$ref": "#/$defs/session", "$defs": ["session": session, "drive": drive]])
  }

  @Test func aReferenceIsCheckedAsTheKindItNames() {
    #expect(schema.unsupportedKeyword == nil)
    #expect(schema.problem(with: ["prefix": "p"]) == nil)
    #expect(schema.problem(with: ["prefix": "p", "drives": [["letter": "D:"]]]) == nil)
    #expect(schema.problem(with: ["drives": []]) != nil)
    #expect(schema.problem(with: ["prefix": "p", "drives": [["path": "x"]]]) != nil)
  }

  /// docs/wrappfile/types.md § "Kinds" - --default=<value> is its value when it isn't given.
  @Test func aFieldLeftOutTakesItsDefault() {
    #expect(schema.filled(["prefix": "p"]) == ["prefix": "p", "drives": []])
    #expect(
      schema.filled(["prefix": "p", "drives": [["letter": "D:"]]])
        == ["prefix": "p", "drives": [["letter": "D:", "label": "C"]]])
    let list = Schema(json: ["type": "array", "items": schema.json])
    #expect(list.filled([["prefix": "p"]]) == [["prefix": "p", "drives": []]])
    #expect(schema.filled("not a record") == "not a record")
  }

  /// A `$ref` is resolved in the `$defs` at its schema's own root; any other is refused.
  @Test func aReferenceOutsideTheDocumentIsRefused() {
    #expect(Schema(json: ["$ref": "#/$defs/missing"]).unsupportedKeyword == "$ref")
    #expect(Schema(json: ["$ref": "https://example.com/s.json"]).unsupportedKeyword == "$ref")
    #expect(
      Schema(json: ["type": "array", "items": ["$defs": ["a": [:]], "type": "string"]])
        .unsupportedKeyword == "$defs")
  }

  /// A part of a schema keeps the `$defs` its `$ref`s need.
  @Test func aPartKeepsItsDefinitions() {
    let list = Schema(json: [
      "type": "array", "items": ["$ref": "#/$defs/drive"], "$defs": ["drive": drive],
    ])
    #expect(list.items?.problem(with: ["letter": "D:"]) == nil)
    #expect(list.items?.problem(with: ["letter": 1]) != nil)
  }
}
