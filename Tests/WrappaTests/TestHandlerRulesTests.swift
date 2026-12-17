import Foundation
import Testing
import WrappaTestSupport

/// The tools M5b's `plan/`, `lint/` and `fmt/` cases and M5c's `build/` and `launch/` cases
/// register, checked before wrappa
/// speaks to them (Tests/Fixtures/README.md, under "Handlers in a `.wap` file"):
/// `wrappa-test-handler`'s rules mode, every rules file, and the cases' `/bin/sh`
/// handlers. What's checked here is the tools, not wrappa, so nothing is cited.
@Suite struct TestHandlerRulesTests {
  static let rules = """
    [{"when": {"action": "signature", "name": "PATCH"}, "answer": {"signature": {"used-in": ["build"]}}},
     {"when": {"action": "describe", "context": {"folder": {"$matches": "/game$"}}}, "stderr": "described",
      "answer": {"statements": []}}]
    """

  /// The test handler started in rules mode, given `rules`.
  static func started(in folder: URL) throws -> HandlerDriver {
    let file = folder.appending(path: "rules.json")
    try rules.write(to: file, atomically: true, encoding: .utf8)
    return try HandlerDriver(
      program: try TestHandlerTests.handlerProgram(),
      arguments: ["rules", file.path(percentEncoded: false)])
  }

  @Test func answersEachRequestByTheFirstRuleItMatches() async throws {
    let folder = try temporaryFolder("rules")
    defer { try? FileManager.default.removeItem(at: folder) }
    let handler = try Self.started(in: folder)
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#),
      try JSONValue(
        text:
          #"{"→": {"type": "request", "id": "d1", "action": "describe", "context": {"folder": "/x/game"}}}"#
      ),
      try JSONValue(text: #"{"←": {"type": "response", "id": "d1", "statements": []}}"#),
      try JSONValue(
        text: #"{"→": {"type": "request", "id": "g1", "action": "signature", "name": "PATCH"}}"#),
      try JSONValue(
        text: #"{"←": {"type": "response", "id": "g1", "signature": {"used-in": ["build"]}}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil, "\(handler.standardError)")
    #expect(await handler.waitForExit() == "0")
    let lines = handler.standardError.split(separator: "\n").map(String.init)
    #expect(
      lines == [
        "described", "rules: wrappa-test-handler rule 2",
        "rules: wrappa-test-handler rule 1",
      ])
  }

  @Test func refusesARequestNoRuleMatches() async throws {
    let folder = try temporaryFolder("rules")
    defer { try? FileManager.default.removeItem(at: folder) }
    let handler = try Self.started(in: folder)
    let played = try await handler.play([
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
    #expect(await handler.waitForExit() == "0")
    #expect(handler.standardError.contains("rules: wrappa-test-handler no rule for "))
  }

  /// A rules script (`#!` and the test handler, then its rules) answers by its rules,
  /// and a rule's `do` sends its own requests, checks their answers, and runs scripts
  /// given the request's tree, input and what an answer carried.
  @Test func aRulesScriptDoesARulesWork() async throws {
    let folder = try temporaryFolder("rules-script")
    defer { try? FileManager.default.removeItem(at: folder) }
    let tree = folder.appending(path: "tree")
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let rules = folder.appending(path: "rules.json")
    try #"""
    [{"when": {"action": "execute"},
      "do": [{"request": {"action": "download", "path": "https://example.com/a.zip"},
              "expect": {"path": {"$matches": "a\\.zip$"}}, "as": "GOT"},
             {"sh": "printf '%s %s' \"$INPUT_FILE\" \"$GOT\" > \"$TREE/out\"; echo worked >&2"},
             {"request": {"action": "call", "instruction": "RUN"}, "expect": {"ok": true}}],
      "answer": {}}]
    """#.write(to: rules, atomically: true, encoding: .utf8)
    let script = folder.appending(path: "bin/fonts")
    try HandlerUses.writeRulesScript(at: script, rules: rules, placeholders: [:])
    let handler = try HandlerDriver(program: script.path(percentEncoded: false))
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#),
      try JSONValue(
        text: """
          {"→": {"type": "request", "id": "e1", "action": "execute", "input": {"file": "x.ini"}, "tree": "\(tree.path(percentEncoded: false))"}}
          """),
      try JSONValue(
        text:
          #"{"←": {"type": "request", "id": {"$capture": "d"}, "action": "download", "path": "https://example.com/a.zip"}}"#
      ),
      try JSONValue(text: #"{"→": {"type": "response", "id": {"$ref": "d"}, "path": "/t/a.zip"}}"#),
      try JSONValue(
        text: #"{"←": {"type": "request", "id": {"$capture": "c"}, "action": "call"}}"#),
      try JSONValue(text: #"{"→": {"type": "response", "id": {"$ref": "c"}, "ok": true}}"#),
      try JSONValue(text: #"{"←": {"type": "response", "id": "e1", "error": {"$absent": true}}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil, "\(played ?? "")\n\(handler.standardError)")
    #expect(await handler.waitForExit() == "0")
    #expect(
      (try? String(contentsOf: tree.appending(path: "out"), encoding: .utf8)) == "x.ini /t/a.zip")
    #expect(handler.standardError.contains("rules: fonts rule 1\n"))
    #expect(handler.standardError.contains("worked\n"))
  }

  /// A rule's answer is filled in from the request's own text properties
  /// (`${REQUEST_<NAME>}`) and its work's `as`, and its scripts are given the request's
  /// as `REQUEST_<NAME>`; any other `${…}` is left as written.
  @Test func anAnswerIsFilledInFromTheRequest() async throws {
    let folder = try temporaryFolder("rules-script")
    defer { try? FileManager.default.removeItem(at: folder) }
    let temp = folder.appending(path: "temp")
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let rules = folder.appending(path: "rules.json")
    try #"""
    [{"when": {"action": "download"},
      "do": [{"sh": "printf '%s' \"$REQUEST_PATH\" > \"$REQUEST_TEMP/got.txt\""}],
      "answer": {"path": "${REQUEST_TEMP}/got.txt", "note": "${handler.path} ${NOT_ONE}"}}]
    """#.write(to: rules, atomically: true, encoding: .utf8)
    let script = folder.appending(path: "ftp")
    try HandlerUses.writeRulesScript(at: script, rules: rules, placeholders: [:])
    let handler = try HandlerDriver(program: script.path(percentEncoded: false))
    var tempPath = temp.path(percentEncoded: false)
    if tempPath.hasSuffix("/") { tempPath.removeLast() }
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello"}}"#),
      try JSONValue(
        text: """
          {"→": {"type": "request", "id": "d1", "action": "download", "path": "ftp://a/b.zip", "temp": "\(tempPath)"}}
          """),
      try JSONValue(
        text: """
          {"←": {"type": "response", "id": "d1", "path": "\(tempPath)/got.txt", "note": "${handler.path} ${NOT_ONE}"}}
          """),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil, "\(played ?? "")\n\(handler.standardError)")
    #expect(await handler.waitForExit() == "0")
    #expect(
      (try? String(contentsOf: temp.appending(path: "got.txt"), encoding: .utf8))
        == "ftp://a/b.zip")
  }

  /// A rule's work that gets an answer it didn't expect answers its request with an
  /// `error` saying why.
  @Test func aRulesWorkFailsOnAnAnswerNotExpected() async throws {
    let folder = try temporaryFolder("rules-script")
    defer { try? FileManager.default.removeItem(at: folder) }
    let rules = folder.appending(path: "rules.json")
    try """
    [{"when": {"action": "execute"},
      "do": [{"request": {"action": "call", "instruction": "RUN"}, "expect": {"ok": true}}],
      "answer": {}}]
    """.write(to: rules, atomically: true, encoding: .utf8)
    let script = folder.appending(path: "fonts")
    try HandlerUses.writeRulesScript(at: script, rules: rules, placeholders: [:])
    let handler = try HandlerDriver(program: script.path(percentEncoded: false))
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello"}}"#),
      try JSONValue(text: #"{"→": {"type": "request", "id": "e1", "action": "execute"}}"#),
      try JSONValue(
        text: #"{"←": {"type": "request", "id": {"$capture": "c"}, "action": "call"}}"#),
      try JSONValue(
        text: #"{"→": {"type": "response", "id": {"$ref": "c"}, "error": "not declared"}}"#),
      try JSONValue(
        text: #"{"←": {"type": "response", "id": "e1", "error": {"$matches": "^rules: do 1: "}}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil, "\(played ?? "")\n\(handler.standardError)")
    #expect(await handler.waitForExit() == "0")
  }

  /// A script's output, kept with `as`, fills a later request's `{"$number": "${NAME}"}`
  /// as a number, and a request's whole-number property is a script's `REQUEST_<NAME>`:
  /// what a process step's `started` and a `stop` need.
  @Test func aScriptsOutputFillsANumberAndARequestsNumberIsAVariable() async throws {
    let folder = try temporaryFolder("rules-script")
    defer { try? FileManager.default.removeItem(at: folder) }
    let temp = folder.appending(path: "temp")
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    var tempPath = temp.path(percentEncoded: false)
    if tempPath.hasSuffix("/") { tempPath.removeLast() }
    let rules = folder.appending(path: "rules.json")
    try #"""
    [{"when": {"action": "execute"},
      "do": [{"sh": "echo 4182", "as": "PID"},
             {"request": {"action": "started", "path": "/bin/x", "pid": {"$number": "${PID}"}}, "expect": {"ok": true}}],
      "answer": {}},
     {"when": {"action": "stop"},
      "do": [{"sh": "printf '%s' \"$REQUEST_PID\" > \"$TEMP_FOLDER/pid.txt\""}],
      "answer": {}}]
    """#.replacingOccurrences(of: "$TEMP_FOLDER", with: tempPath)
      .write(to: rules, atomically: true, encoding: .utf8)
    let script = folder.appending(path: "wine")
    try HandlerUses.writeRulesScript(at: script, rules: rules, placeholders: [:])
    let handler = try HandlerDriver(program: script.path(percentEncoded: false))
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello"}}"#),
      try JSONValue(text: #"{"→": {"type": "request", "id": "e1", "action": "execute"}}"#),
      try JSONValue(
        text:
          #"{"←": {"type": "request", "id": {"$capture": "s"}, "action": "started", "path": "/bin/x", "pid": 4182}}"#
      ),
      try JSONValue(text: #"{"→": {"type": "response", "id": {"$ref": "s"}, "ok": true}}"#),
      try JSONValue(text: #"{"←": {"type": "response", "id": "e1", "error": {"$absent": true}}}"#),
      try JSONValue(text: #"{"→": {"type": "request", "id": "x1", "action": "stop", "pid": 77}}"#),
      try JSONValue(text: #"{"←": {"type": "response", "id": "x1", "error": {"$absent": true}}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil, "\(played ?? "")\n\(handler.standardError)")
    #expect(await handler.waitForExit() == "0")
    #expect((try? String(contentsOf: temp.appending(path: "pid.txt"), encoding: .utf8)) == "77")
  }

  /// Every rules file the cases place is a list of rules, each with `when` and `answer`,
  /// and nothing else but `stderr`, `times` and `do`, each of whose steps is one it knows.
  @Test func everyRulesFileIsReadable() throws {
    var count = 0
    for area in ["plan", "lint", "fmt", "build", "launch"] {
      for fixture in try FixtureCase.all(in: area) {
        let info = try JSONValue(data: Data(contentsOf: fixture.file("case.json")))
        guard case .object(let object) = info else { continue }
        let placed = [object["rules"], object["rules-script"]].flatMap { entry -> [JSONValue] in
          if case .object(let handlers)? = entry { Array(handlers.values) } else { [] }
        }
        for case .string(let file) in placed {
          let rules = try JSONValue(data: Data(contentsOf: fixture.file(file)))
          guard case .array(let list) = rules, !list.isEmpty else {
            Issue.record("\(fixture.name)/\(file) isn't a list of rules")
            continue
          }
          for case .object(let rule) in list {
            #expect(rule["when"] != nil && rule["answer"] != nil, "\(fixture.name): \(rule)")
            #expect(
              Set(rule.keys).isSubset(of: ["when", "answer", "stderr", "times", "do"]),
              "\(fixture.name): \(rule)")
            if case .array(let steps)? = rule["do"] {
              for case .object(let step) in steps {
                #expect(
                  step.keys.contains {
                    ["request", "send", "await", "sh", "stderr", "hang", "exit"].contains($0)
                  }
                    && Set(step.keys).isSubset(of: [
                      "request", "send", "await", "expect", "as", "sh", "stderr", "hang", "exit",
                    ]), "\(fixture.name): \(step)")
              }
            }
            count += 1
          }
        }
      }
    }
    #expect(count > 20)
  }

  /// Every `/bin/sh` handler in a `plan/`, `lint/`, `fmt/`, `build/` or `launch/` case is one a stock Mac's
  /// shell runs: started, it answers `hello`, and exits once its end is closed.
  @Test func everyScriptHandlerAnswersHello() async throws {
    var scripts: [URL] = []
    for area in ["plan", "lint", "fmt", "build", "launch"] {
      let folder = Repo.fixtures.appending(path: area)
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey])
      for case let file as URL in enumerator?.allObjects ?? [] {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
          text.hasPrefix("#!/bin/sh\n"), text.contains("<&3")
        else { continue }
        scripts.append(file)
      }
    }
    #expect(scripts.count >= 3)
    for script in scripts {
      let handler = try HandlerDriver(program: script.path(percentEncoded: false))
      let played = try await handler.play(
        [
          try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
          try JSONValue(text: #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#),
          try JSONValue(text: #"{"→end": true}"#),
        ], timeout: .seconds(60))
      #expect(played == nil, "\(script.path): \(played ?? "")")
      #expect(await handler.waitForExit() != nil, "\(script.path) didn't exit once closed")
    }
  }
}
