import Testing
import WrappaTestSupport

@Suite struct JSONSubsetTests {
  private func difference(_ expected: String, _ actual: String) throws -> JSONSubset.Difference? {
    JSONSubset.difference(
      expected: try JSONValue(text: expected), actual: try JSONValue(text: actual))
  }

  @Test func ignoresKeysTheCaseIsNotAbout() throws {
    #expect(try difference(#"{"a": 1}"#, #"{"a": 1, "b": 2}"#) == nil)
  }

  @Test func anyMatchesWhateverIsThere() throws {
    #expect(try difference(#"{"a": {"$any": true}}"#, #"{"a": [1, {"b": null}]}"#) == nil)
    #expect(try difference(#"{"a": {"$any": true}}"#, #"{"b": 1}"#)?.path == "$.a")
  }

  @Test func failsOnAMissingKey() throws {
    let found = try difference(#"{"a": 1, "b": 2}"#, #"{"a": 1}"#)
    #expect(found?.path == "$.b")
  }

  @Test func failsOnADifferentValue() throws {
    let found = try difference(#"{"a": "x"}"#, #"{"a": "y"}"#)
    #expect(found?.path == "$.a")
    #expect(found?.reason == #"expected "x", found "y""#)
  }

  @Test func matchesArraysByElement() throws {
    #expect(try difference(#"[{"a": 1}, {"b": 2}]"#, #"[{"a": 1, "z": 0}, {"b": 2}]"#) == nil)
    #expect(try difference(#"[1, 2]"#, #"[2, 1]"#)?.path == "$[0]")
  }

  @Test func failsWhenAnArrayIsLongerOrShorter() throws {
    #expect(try difference(#"[1, 2]"#, #"[1, 2, 3]"#)?.path == "$")
    #expect(try difference(#"[1, 2, 3]"#, #"[1, 2]"#)?.path == "$")
  }

  @Test func reportsTheNestedPathOfTheDifference() throws {
    let found = try difference(
      #"{"steps": [{}, {}, {"network": false}]}"#,
      #"{"steps": [{}, {}, {"network": true}]}"#)
    #expect(found?.path == "$.steps[2].network")
  }

  @Test func nullMeansPresentAndNull() throws {
    #expect(try difference(#"{"a": null}"#, #"{"a": null}"#) == nil)
    #expect(try difference(#"{"a": null}"#, #"{}"#)?.path == "$.a")
    #expect(try difference(#"{"a": null}"#, #"{"a": 0}"#)?.path == "$.a")
  }

  @Test func absentMeansTheKeyMustNotBeThere() throws {
    #expect(try difference(#"{"a": {"$absent": true}}"#, #"{"b": 1}"#) == nil)
    #expect(try difference(#"{"a": {"$absent": true}}"#, #"{"a": null}"#)?.path == "$.a")
  }

  @Test func notNullMeansPresentAndNotNull() throws {
    #expect(try difference(#"{"a": {"$not": null}}"#, #"{"a": 0}"#) == nil)
    #expect(try difference(#"{"a": {"$not": null}}"#, #"{"a": "x"}"#) == nil)
    #expect(try difference(#"{"a": {"$not": null}}"#, #"{"a": null}"#)?.path == "$.a")
    #expect(try difference(#"{"a": {"$not": null}}"#, #"{}"#)?.path == "$.a")
  }

  @Test func absentIsNotAnItem() throws {
    #expect(try difference(#"[{"$absent": true}]"#, #"[1]"#)?.path == "$[0]")
  }

  @Test func tellsBooleansFromNumbers() throws {
    #expect(try difference(#"{"a": true}"#, #"{"a": 1}"#)?.path == "$.a")
  }

  @Test func matchesFindsTheRegexInAString() throws {
    #expect(try difference(#"{"key": {"$matches": "^[0-9a-f]+$"}}"#, #"{"key": "0af3"}"#) == nil)
    #expect(
      try difference(#"{"key": {"$matches": "^[0-9a-f]+$"}}"#, #"{"key": "xyz"}"#)?.path == "$.key")
    #expect(try difference(#"{"key": {"$matches": "a"}}"#, #"{"key": 1}"#)?.path == "$.key")
    #expect(
      try difference(#"{"m": {"$matches": "data\\.txt"}}"#, #"{"m": "source data.txt differs"}"#)
        == nil)
  }
}
