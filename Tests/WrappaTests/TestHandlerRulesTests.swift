import Foundation
import Testing
import WrappaTestSupport

/// The tools M5b's `plan/`, `lint/` and `fmt/` cases register, checked before wrappa
/// speaks to them (Tests/Fixtures/README.md, under "Handlers in a Wrappfile"):
/// `wrappa-test-handler`'s rules mode, every rules file, and the cases' `/bin/sh`
/// handlers. What's checked here is the tools, not wrappa, so nothing is cited.
@Suite struct TestHandlerRulesTests {
  static let rules = """
    [{"when": {"action": "signature", "name": "PATCH"}, "answer": {"signature": {"used-in": ["build"]}}},
     {"when": {"action": "describe", "context": {"folder": {"$matches": "/game$"}}}, "stderr": "described",
      "answer": {"steps": []}}]
    """

  /// The test handler started in rules mode, given `rules`.
  static func started(in folder: URL) throws -> HandlerDriver {
    let file = folder.appending(path: "rules.json")
    try rules.write(to: file, atomically: true, encoding: .utf8)
    return try HandlerDriver(
      program: try TestHandlerTests.handlerProgram(),
      arguments: ["rules", file.path(percentEncoded: false)])
  }

  @Test func answersEachRequestByTheFirstRuleItMatches() throws {
    let folder = try temporaryFolder("rules")
    defer { try? FileManager.default.removeItem(at: folder) }
    let handler = try Self.started(in: folder)
    let played = try handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#),
      try JSONValue(
        text:
          #"{"→": {"type": "request", "id": "d1", "action": "describe", "context": {"folder": "/x/game"}}}"#
      ),
      try JSONValue(text: #"{"←": {"type": "response", "id": "d1", "steps": []}}"#),
      try JSONValue(
        text: #"{"→": {"type": "request", "id": "g1", "action": "signature", "name": "PATCH"}}"#),
      try JSONValue(
        text: #"{"←": {"type": "response", "id": "g1", "signature": {"used-in": ["build"]}}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil, "\(handler.standardError)")
    #expect(handler.waitForExit() == "0")
    let lines = handler.standardError.split(separator: "\n").map(String.init)
    #expect(
      lines == [
        "described", "rules: wrappa-test-handler rule 2",
        "rules: wrappa-test-handler rule 1",
      ])
  }

  @Test func refusesARequestNoRuleMatches() throws {
    let folder = try temporaryFolder("rules")
    defer { try? FileManager.default.removeItem(at: folder) }
    let handler = try Self.started(in: folder)
    let played = try handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello"}}"#),
      try JSONValue(
        text:
          #"{"→": {"type": "request", "id": "d2", "action": "describe", "context": {"folder": "/x/lib"}}}"#
      ),
      try JSONValue(
        text: #"{"←": {"type": "response", "id": "d2", "error": {"$matches": "^rules: "}}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil)
    #expect(handler.waitForExit() == "0")
    #expect(handler.standardError.contains("rules: wrappa-test-handler no rule for "))
  }

  /// Every rules file the cases place is a list of rules, each with `when` and `answer`,
  /// and nothing else but `stderr` and `times`.
  @Test func everyRulesFileIsReadable() throws {
    var count = 0
    for area in ["plan", "lint", "fmt"] {
      for fixture in try FixtureCase.all(in: area) {
        let info = try JSONValue(data: Data(contentsOf: fixture.file("case.json")))
        guard case .object(let object) = info, case .object(let placed)? = object["rules"]
        else { continue }
        for case .string(let file) in placed.values {
          let rules = try JSONValue(data: Data(contentsOf: fixture.file(file)))
          guard case .array(let list) = rules, !list.isEmpty else {
            Issue.record("\(fixture.name)/\(file) isn't a list of rules")
            continue
          }
          for case .object(let rule) in list {
            #expect(rule["when"] != nil && rule["answer"] != nil, "\(fixture.name): \(rule)")
            #expect(
              Set(rule.keys).isSubset(of: ["when", "answer", "stderr", "times"]),
              "\(fixture.name): \(rule)")
            count += 1
          }
        }
      }
    }
    #expect(count > 20)
  }

  /// Every `/bin/sh` handler in a `plan/`, `lint/` or `fmt/` case is one a stock Mac's
  /// shell runs: started, it answers `hello`, and exits once its end is closed.
  @Test func everyScriptHandlerAnswersHello() throws {
    var scripts: [URL] = []
    for area in ["plan", "lint", "fmt"] {
      let folder = Repo.fixtures.appending(path: area)
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey])
      for case let file as URL in enumerator ?? .init() {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
          text.hasPrefix("#!/bin/sh\n"), text.contains("<&3")
        else { continue }
        scripts.append(file)
      }
    }
    #expect(scripts.count >= 3)
    for script in scripts {
      let handler = try HandlerDriver(program: script.path(percentEncoded: false))
      let played = try handler.play(
        [
          try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
          try JSONValue(text: #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#),
          try JSONValue(text: #"{"→end": true}"#),
        ], timeout: .seconds(60))
      #expect(played == nil, "\(script.path): \(played ?? "")")
      #expect(handler.waitForExit() != nil, "\(script.path) didn't exit once closed")
    }
  }
}
