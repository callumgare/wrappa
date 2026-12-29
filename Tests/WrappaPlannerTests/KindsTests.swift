import Testing
import WrappaExtensionKit

@testable import WrappaPlanner

/// @see docs/wrapp/types.md § "Kinds"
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

/// @see docs/wrapp/types.md § "A value in a word"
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

/// @see docs/wrapp/types.md § "A variable's or constant's kind"
@Suite struct InferredKindTests {
  @Test func aValueGivesItsKind() {
    #expect(Kinds.inferred(from: 0) == .number)
    #expect(Kinds.inferred(from: "a") == .text)
    #expect(Kinds.inferred(from: [640, 800]) == .list(of: .number))
  }

  @Test func anObjectTakesExactlyItsFields() throws {
    let window = try #require(Kinds.inferred(from: ["width": 800, "height": 600]))
    #expect(window.problem(with: ["width": 900, "height": 700]) == nil)
    #expect(
      window.problem(with: ["widht": 900, "height": 600])
        == #"expected a field width, missing from {"height":600,"widht":900}"#)
    #expect(
      window.problem(with: ["width": 900, "height": 600, "depth": 1])
        == #"expected only the fields height, width, got depth in {"depth":1,"height":600,"width":900}"#
    )
    #expect(
      window.problem(with: ["width": "wide", "height": 600])
        == #"field width: expected number, got text "wide""#)
  }

  @Test func nullAnEmptyListAndMixedItemsSayNothing() {
    #expect(Kinds.inferred(from: .null) == nil)
    #expect(Kinds.inferred(from: []) == nil)
    #expect(Kinds.inferred(from: [1, "a"]) == nil)
    #expect(Kinds.inferred(from: ["a": .null]) == nil)
  }
}

/// @see docs/wrapp/types.md § "The JSON form"
@Suite struct SchemaCheckTests {
  @Test func boundsAreANumbersOrAListsLength() {
    let size = Schema.number.with("minimum", 1).with("maximum", 5)
    #expect(size.problem(with: 5) == nil)
    #expect(size.problem(with: 6) == #"expected at most 5, got 6"#)
    #expect(size.problem(with: 0) == #"expected at least 1, got 0"#)
    let few = Schema.list(of: .text).with("minItems", 2).with("maxItems", 3)
    #expect(few.problem(with: ["a", "b"]) == nil)
    #expect(few.problem(with: ["a"]) == #"expected a list of at least 2, got 1: ["a"]"#)
    #expect(
      few.problem(with: ["a", "b", "c", "d"])
        == #"expected a list of at most 3, got 4: ["a","b","c","d"]"#)
  }

  @Test func anIntegerHasNoFraction() {
    #expect(Schema.integer.problem(with: 640) == nil)
    #expect(Schema.integer.problem(with: 640.5) == #"expected integer, got number 640.5"#)
  }

  /// @see docs/wrapp/types.md § "A variable's or constant's kind" - a type list only
  /// ever adds null
  @Test func nullIsAdmittedOnlyByATypeList() {
    #expect(Schema.text.problem(with: .null) == #"expected text, got null"#)
    #expect(Schema.text.admittingNull().problem(with: .null) == nil)
    #expect(Schema.text.admittingNull().problem(with: "a") == nil)
    #expect(Schema.text.admittingNull().problem(with: 1) == #"expected text or null, got number 1"#)
    #expect(Schema.text.admittingNull().type == "string")
    #expect(Schema.kindName(of: Schema.text.admittingNull()) == "text or null")
  }

  @Test func aMapTakesOneKindOfValue() {
    let map = Schema.object.with("additionalProperties", Schema.number.json)
    #expect(map.problem(with: ["a": 1, "b": 2]) == nil)
    #expect(map.problem(with: ["a": "x"]) == #"field a: expected number, got text "x""#)
  }

  /// The subset is strict: a keyword wrappa doesn't support is an error, naming it.
  @Test func anUnsupportedKeywordIsAnError() {
    #expect(Schema(json: ["type": "string", "oneOf": []]).unsupportedKeyword == "oneOf")
    #expect(Schema.list(of: Schema(json: ["if": [:]])).unsupportedKeyword == "if")
    #expect(
      Schema(json: ["type": "string", "minLength": 1]).problem(with: "a")
        == #"the kind uses minLength, which this wrappa doesn't support"#)
    #expect(Schema.text.pattern("^a").oneOf(["a"]).unsupportedKeyword == nil)
  }
}

/// @see docs/wrapp/types.md § "The JSON form" - a module's kinds are under the schema's $defs, and a slot of one is a $ref into them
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
    #expect(
      schema.problem(with: ["drives": []])
        == #"expected a field prefix, missing from {"drives":[]}"#)
    #expect(
      schema.problem(with: ["prefix": "p", "drives": [["path": "x"]]])
        == #"field drives: item 1: expected a field letter, missing from {"path":"x"}"#)
  }

  /// docs/wrapp/types.md § "Kinds" - --default=<value> is its value when it isn't given.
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
    #expect(
      list.items?.problem(with: ["letter": 1]) == #"field letter: expected text, got number 1"#)
  }
}

/// @see docs/wrapp/types.md § "The JSON form" - each keyword taken means what JSON Schema 2020-12 says it means
@Suite struct KindReferenceSiblingTests {
  let record: JSONValue = [
    "type": "object", "properties": ["prefix": ["type": "string"]], "required": ["prefix"],
    "additionalProperties": false,
  ]

  /// A keyword beside a `$ref` applies as well as the kind it names (clarified 2026-12-11).
  @Test func aKeywordBesideAReferenceApplies() {
    let schema = Schema(json: [
      "$ref": "#/$defs/session", "enum": [["prefix": "a"]], "$defs": ["session": record],
    ])
    #expect(schema.unsupportedKeyword == nil)
    #expect(schema.problem(with: ["prefix": "a"]) == nil)
    #expect(
      schema.problem(with: ["prefix": "zzz"])
        == #"expected one of {"prefix":"a"}, got {"prefix":"zzz"}"#)
    #expect(
      schema.problem(with: ["other": "a"])
        == #"expected a field prefix, missing from {"other":"a"}"#)
    #expect(schema.dereferenced.json["enum"] == [["prefix": "a"]])
  }

  /// @see docs/wrapp/types.md § "A variable's or constant's kind" - a declared kind admits null only when the declaration's value or default is null
  @Test func aReferencedKindAdmitsNullThroughAnyOf() {
    let schema = Schema(json: ["$ref": "#/$defs/session", "$defs": ["session": record]])
    #expect(schema.problem(with: .null) == #"expected object, got null"#)
    let nullable = schema.admittingNull()
    #expect(
      nullable.json == [
        "anyOf": [["$ref": "#/$defs/session"], ["type": "null"]], "$defs": ["session": record],
      ])
    #expect(nullable.unsupportedKeyword == nil)
    #expect(nullable.admitsNull)
    #expect(nullable.problem(with: .null) == nil)
    #expect(nullable.problem(with: ["prefix": "p"]) == nil)
    #expect(nullable.problem(with: ["prefix": 1]) == #"field prefix: expected text, got number 1"#)
    #expect(Schema.kindName(of: nullable) == "session or null")
  }

  /// `anyOf` is taken only as a kind a `$ref` names, or `null` (clarified 2026-12-11).
  @Test func anyOtherAnyOfIsRefused() {
    #expect(
      Schema(json: ["anyOf": [["type": "string"], ["type": "number"]]]).unsupportedKeyword
        == "anyOf")
    #expect(
      Schema(json: [
        "anyOf": [["$ref": "#/$defs/s"], ["type": "null"]], "type": "object",
        "$defs": ["s": record],
      ]).unsupportedKeyword == "anyOf")
  }

  /// A kind's `$defs` below a schema's root, as a field's or an item's, move to its root.
  @Test func definitionsBelowTheRootAreHoisted() {
    let field = Schema(json: ["$ref": "#/$defs/session", "$defs": ["session": record]])
    let data = Schema(json: [
      "type": "object", "properties": ["s": field.admittingNull().json],
    ]).hoistingDefs()
    #expect(data.unsupportedKeyword == nil)
    #expect(data.defs["session"] == record)
    #expect(data.problem(with: ["s": ["prefix": "p"]]) == nil)
    #expect(data.problem(with: ["s": .null]) == nil)
  }
}
