import Foundation
import Testing
import WrappaTestSupport

/// The handler fixtures' own tools, checked before wrappa speaks to them
/// (Tests/Fixtures/README.md, under `handlers/`): `wrappa-test-handler`'s replay mode, and
/// the cases' `/bin/sh` handlers, each started as wrappa starts one (unsandboxed) by the
/// test driver. What's checked here is the tools, not wrappa, so nothing is cited.
@Suite struct TestHandlerTests {
  static func handlerProgram() throws -> String {
    try builtProductsFolder().appending(path: "wrappa-test-handler").path(percentEncoded: false)
  }

  /// A transcript in a temporary folder.
  static func transcript(_ lines: [String], in folder: URL) throws -> URL {
    let file = folder.appending(path: "transcript.jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    return file
  }

  static let exchange = [
    #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#,
    #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#,
    #"{"→": {"type": "request", "id": {"$capture": "g"}, "action": "signature", "name": {"$absent": true}}}"#,
    #"{"←": {"type": "response", "id": {"$ref": "g"}, "signature": {"used-in": ["build"]}}}"#,
    #"{"stderr": "answered"}"#,
  ]

  @Test func replaysATranscriptCapturingIds() async throws {
    let folder = try temporaryFolder("replay")
    defer { try? FileManager.default.removeItem(at: folder) }
    let handler = try HandlerDriver(
      program: try Self.handlerProgram(),
      arguments: [
        "replay", try Self.transcript(Self.exchange, in: folder).path(percentEncoded: false),
      ])
    try handler.send(
      try JSONValue(text: #"{"type": "hello", "protocols": ["wrappa-extension/1"]}"#))
    let hello = try JSONValue(text: try #require(try await handler.receiveLine()))
    #expect(hello == (try JSONValue(text: #"{"type": "hello", "protocol": "wrappa-extension/1"}"#)))
    try handler.send(
      try JSONValue(text: #"{"type": "request", "id": "x7", "action": "signature"}"#))
    let response = try JSONValue(text: try #require(try await handler.receiveLine()))
    #expect(
      JSONSubset.difference(
        expected: try JSONValue(text: #"{"type": "response", "id": "x7"}"#), actual: response)
        == nil)
    handler.closeChannel()
    #expect(await handler.waitForExit() == "0")
    #expect(handler.standardError.contains("replay: done\n"))
    #expect(handler.standardError.contains("answered\n"))
    #expect(!handler.standardError.contains("mismatch"))
  }

  @Test func answersAMismatchWithAnError() async throws {
    let folder = try temporaryFolder("replay")
    defer { try? FileManager.default.removeItem(at: folder) }
    let handler = try HandlerDriver(
      program: try Self.handlerProgram(),
      arguments: [
        "replay", try Self.transcript(Self.exchange, in: folder).path(percentEncoded: false),
      ])
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello"}}"#),
      try JSONValue(
        text: #"{"→": {"type": "request", "id": "x8", "action": "signature", "name": "GREET"}}"#),
      try JSONValue(
        text: #"{"←": {"type": "response", "id": "x8", "error": {"$matches": "^replay: "}}}"#),
    ])
    #expect(played == nil)
    #expect(await handler.waitForExit() == "3")
    #expect(handler.standardError.contains("replay: mismatch at line 3: $.name"))
    #expect(!handler.standardError.contains("replay: done"))
  }

  @Test func playsATranscriptBesideItself() async throws {
    let folder = try temporaryFolder("replay")
    defer { try? FileManager.default.removeItem(at: folder) }
    let copy = folder.appending(path: "bin/handler")
    try FileManager.default.createDirectory(
      at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: try Self.handlerProgram()), to: copy)
    try ([Self.exchange[0], Self.exchange[1], #"{"→end": true}"#].joined(separator: "\n") + "\n")
      .write(
        to: folder.appending(path: "bin/handler.replay.jsonl"), atomically: true, encoding: .utf8)
    let handler = try HandlerDriver(program: copy.path(percentEncoded: false))
    let played = try await handler.play([
      try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
      try JSONValue(text: #"{"←": {"type": "hello", "protocol": "wrappa-extension/1"}}"#),
      try JSONValue(text: #"{"→end": true}"#),
    ])
    #expect(played == nil)
    #expect(await handler.waitForExit() == "0")
    #expect(handler.standardError.contains("replay: done"))
  }

  @Test func endsQuietlyWhereATranscriptAllowsTheEnd() async throws {
    let folder = try temporaryFolder("replay")
    defer { try? FileManager.default.removeItem(at: folder) }
    let lines = [
      Self.exchange[0], Self.exchange[1],
      #"{"→": {"type": "request"}, "or-end": true}"#, #"{"←": {"type": "response"}}"#,
    ]
    let handler = try HandlerDriver(
      program: try Self.handlerProgram(),
      arguments: ["replay", try Self.transcript(lines, in: folder).path(percentEncoded: false)])
    #expect(
      try await handler.play([
        try JSONValue(text: #"{"→": {"type": "hello", "protocols": ["wrappa-extension/1"]}}"#),
        try JSONValue(text: #"{"←": {"type": "hello"}}"#), try JSONValue(text: #"{"→end": true}"#),
      ]) == nil)
    #expect(await handler.waitForExit() == "0")
    #expect(handler.standardError.contains("replay: done"))
  }

  /// Every transcript and exchange in `handlers/` holds only the lines its format has.
  @Test func everyRecordedExchangeIsReadable() throws {
    let keys: Set<String> = [
      "→", "←", "←raw", "→raw", "stdout", "stderr", "→end", "none-within", "hang", "exit",
    ]
    var count = 0
    for file in try Self.fixtureFiles(where: { $0.hasSuffix(".jsonl") }) {
      for line in try Exchange.read(file) {
        guard case .object(let object) = line else {
          Issue.record("\(file.lastPathComponent): \(line) isn't an object")
          continue
        }
        let kinds = Set(object.keys).subtracting(["or-end"])
        #expect(kinds.count == 1 && keys.isSuperset(of: kinds), "\(file.path): \(line)")
        count += 1
      }
    }
    #expect(count > 0)
  }

  /// Every `/bin/sh` handler in `handlers/` is one a stock Mac's shell runs: started, it
  /// answers `hello`, and exits once its end of descriptor 3 is closed.
  @Test func everyScriptHandlerAnswersHello() async throws {
    let scripts = try Self.fixtureFiles { _ in true }.filter { file in
      guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
      return text.hasPrefix("#!/bin/sh\n") || text.hasPrefix("#!/usr/bin/env sh\n")
    }
    #expect(scripts.count > 10)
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

  static func fixtureFiles(where wanted: (String) -> Bool) throws -> [URL] {
    let area = Repo.fixtures.appending(path: "handlers")
    let enumerator = FileManager.default.enumerator(
      at: area, includingPropertiesForKeys: [.isRegularFileKey])
    return (enumerator?.compactMap { $0 as? URL } ?? []).filter {
      (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        && wanted($0.lastPathComponent)
    }.sorted { $0.path < $1.path }
  }
}
