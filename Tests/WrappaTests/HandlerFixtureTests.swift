import Foundation
import Testing
// The handlers/ runner (Tests/Fixtures/README.md, under `handlers/`), driving a handler
// through `Wrappa`'s handler hooks (`handlerImplementation`, `handlerAsking`, the one the
// planner asks through, and `endHandlers`) and the kit's `HandlerServer` in-process.
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaTestHandlerTypes
import WrappaTestSupport
import WrappaTestcoreHandlers

@_spi(Testing) @testable import Wrappa

/// Spec-first cases for executable handlers and the extension protocol: what wrappa sends
/// and concludes (`"do": "ask"`, a watch: `"watch"`), and what the kit answers (`"kit"`),
/// testcore's handlers too, as a program and as a core module's are served (`"core"`).
@Suite struct HandlerFixtureTests {
  @Test(arguments: try readyFixtures(in: "handlers"))
  func handlersAsTheSpecSays(fixture original: FixtureCase) async throws {
    let info = try WrappaTestSupport.JSONValue(
      data: Data(contentsOf: original.file("case.json")))
    switch info["do"] {
    case .string("ask")?: try await HandlerAskCase(original: original).run()
    case .string("kit")?: try await HandlerKitCase(original: original, info: info).run()
    case .string("core")?:
      try await HandlerKitCase(original: original, info: info, testcore: true).run()
    case .string("watch")?: try await HandlerWatchCase(original: original).run()
    default: Issue.record("\(original.name): `do` is ask, kit, core or watch")
    }
  }
}

/// The path of `wrappa-test-handler`, as `swift test` built it.
func testHandlerProgram() throws -> URL {
  try builtProductsFolder().appending(path: "wrappa-test-handler")
}

/// A `"do": "ask"` case: its handler read as a `REGISTER` line reads it, then asked.
struct HandlerAskCase {
  let original: FixtureCase

  func run() async throws {
    let prepared = try await prepared(original, copying: true)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let copy = fixture.folder
    let info = prepared.info
    // `$HANDLER` is for the `.wap` file cases M5b on add, replaced in their files.
    let placeholders = fixture.placeholders
    try placeReplays(info, in: copy)
    if case .object(let beside)? = info["beside"] {
      for case (let name, .string(let text)) in beside {
        try text.write(
          to: copy.deletingLastPathComponent().appending(path: name), atomically: true,
          encoding: .utf8)
      }
    }
    defer { killLeftovers(of: copy) }

    let log = LogLines()
    let caches = try temporaryFolder("handler-caches")
    defer { FixtureTree.remove(caches) }
    let roots = try fixtureRoots(under: caches.appending(path: "roots"))
    func makeWrappa() throws -> Wrappa {
      var wrappa = try fixtureWrappa(
        fixture, caches: caches, roots: roots, log: { log.append($0) })
      let limit = info["handler-time-limit"]?.numberValue
      let hello = info["hello-time-limit"]?.numberValue
      if limit != nil || hello != nil {
        // M5a: the time limits a debug build reads from WRAPPA_TEST_HANDLER_TIMEOUT, given
        // to this Wrappa alone, so cases running at once don't shorten each other's.
        wrappa = try wrappa.withHandlerTimeLimit(
          limit.map { .seconds($0) }, hello: hello.map { .seconds($0) } ?? testHelloTimeLimit)
      }
      return wrappa
    }
    var wrappa = try makeWrappa()
    let request = fixtureRequest(fixture)
    let registered = try registration(info, in: copy)

    guard case .array(let asks)? = info["asks"] else {
      Issue.record("\(original.name): no asks")
      return
    }
    var answers: [WrappaTestSupport.JSONValue] = []
    if info["asks-at-once"] == .bool(true) {
      let current = wrappa
      answers = await withTaskGroup(of: (Int, WrappaTestSupport.JSONValue).self) { group in
        for (index, ask) in asks.enumerated() {
          group.addTask {
            (index, await Self.answer(ask, wrappa: current, registered, request))
          }
        }
        var found: [(Int, WrappaTestSupport.JSONValue)] = []
        for await answer in group { found.append(answer) }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
      }
    } else {
      for ask in asks {
        if case .object(let before)? = ask["before"] {
          try await doBefore(before, in: copy)
        }
        if ask["new-wrappa"] == .bool(true) {
          await wrappa.endHandlers()  // M5a
          wrappa = try makeWrappa()
        }
        answers.append(await Self.answer(ask, wrappa: wrappa, registered, request))
      }
    }
    // What a finished plan does: its handlers' processes are ended.
    await wrappa.endHandlers()  // M5a

    try check(answers, fixture: fixture, placeholders: placeholders)
    try checkLog(
      log.json, fixture: fixture, placeholders: placeholders, replay: info["replay"] != nil)
    // requests.json, and after's absent paths.
    try prepared.checkAfter(caches: caches, placeholders: placeholders)
    #expect(leftovers(of: copy).isEmpty, "processes left running from \(copy.path)")
  }

  /// `log.json`, and for a replay, that it matched its last line and nothing else.
  func checkLog(
    _ lines: [WrappaTestSupport.JSONValue], fixture: FixtureCase,
    placeholders: [String: String], replay: Bool
  ) throws {
    if FileManager.default.fileExists(
      atPath: fixture.file("log.json").path(percentEncoded: false))
    {
      let expected = try fixture.expectedJSON("log.json").replacing(placeholders)
      let difference = JSONSubset.eventsDifference(expected: expected, events: lines)
      #expect(
        difference == nil,
        "\(difference!)\nlog:\n\(lines.map(\.description).joined(separator: "\n"))")
    }
    guard replay else { return }
    let messages = lines.compactMap { line -> String? in
      guard line["category"] == .string("handlers"), case .string(let text)? = line["message"]
      else { return nil }
      return text
    }
    #expect(
      messages.contains { $0.contains("replay: done") },
      "the replay never matched its last line:\n\(messages.joined(separator: "\n"))")
    #expect(
      !messages.contains { $0.contains("replay: mismatch") },
      "\(messages.filter { $0.contains("replay: mismatch") })")
  }

  /// One ask: the handler's response, or the failure as `errorJSON` gives it.
  static func answer(
    _ ask: WrappaTestSupport.JSONValue, wrappa: Wrappa, _ registered: HandlerRegistration,
    _ request: BuildRequest
  ) async -> WrappaTestSupport.JSONValue {
    guard case .object(var send)? = ask["send"] else { return .null }
    do {
      let provider = send.removeValue(forKey: "provider")?.stringValue ?? ""
      let action = send.removeValue(forKey: "action")?.stringValue ?? ""
      let phase = send.removeValue(forKey: "phase")?.stringValue ?? ""
      let name = send.removeValue(forKey: "name")?.stringValue
      // M5a: the handler's implementation, worked out from its registration as a REGISTER
      // line's is, then asked through what the planner asks through (D8), in the planning
      // sandbox, with the build's access:
      // docs/extensions/executable-handlers.md § "Registering one"
      let implementation = try await wrappa.handlerImplementation(
        path: registered.path, checksum: registered.checksum, folder: registered.folder,
        access: request.access)
      let response = try await wrappa.handlerAsking.ask(
        implementation, provider: provider, action: action, phase: phase, name: name,
        properties: try WrappaExtensionKit.JSONValue(
          json: WrappaTestSupport.JSONValue.object(send).description))
      return .object(["response": try testJSON(response)])
    } catch {
      return .object(["error": errorJSON(error)])
    }
  }

  /// `answers.json`, entry by entry: a response as a subset, an error as `error.json`.
  func check(
    _ answers: [WrappaTestSupport.JSONValue], fixture: FixtureCase,
    placeholders: [String: String]
  ) throws {
    guard case .array(let expected) = try fixture.expectedJSON("answers.json") else {
      Issue.record("\(fixture.name): answers.json is a list")
      return
    }
    #expect(answers.count == expected.count, "\(answers)")
    for (index, (wanted, answer)) in zip(expected, answers).enumerated() {
      let wanted = wanted.replacing(placeholders)
      if let error = wanted["error"] {
        guard answer["error"] != nil else {
          Issue.record("ask \(index + 1) was answered, but the case expects \(error): \(answer)")
          continue
        }
        expectFailure(answer["error"]!, as: error, ask: index + 1)
      } else {
        let difference = JSONSubset.difference(expected: wanted, actual: answer)
        #expect(difference == nil, "ask \(index + 1): \(difference!)\nanswer: \(answer)")
      }
    }
  }

  /// A failure as `error.json` states it, with `message-contains` and `message-lacks`.
  func expectFailure(
    _ actual: WrappaTestSupport.JSONValue, as expected: WrappaTestSupport.JSONValue, ask: Int
  ) {
    guard case .object(var object) = expected else { return }
    let contains = object.removeValue(forKey: "message-contains")?.strings ?? []
    let lacks = object.removeValue(forKey: "message-lacks")?.strings ?? []
    let difference = JSONSubset.difference(expected: .object(object), actual: actual)
    #expect(difference == nil, "ask \(ask): \(difference!)\nerror: \(actual)")
    var messages: [String] = []
    if case .string(let message)? = actual["message"] { messages.append(message) }
    if case .array(let problems)? = actual["problems"] {
      for case .string(let message)? in problems.map({ $0["message"] }) {
        messages.append(message)
      }
    }
    for text in contains {
      #expect(
        messages.contains { $0.contains(text) }, "ask \(ask): no message has \(text): \(messages)"
      )
    }
    for text in lacks {
      #expect(
        !messages.contains { $0.contains(text) }, "ask \(ask): a message has \(text): \(messages)"
      )
    }
  }

  /// The copies `replay` asks for: the test handler at each path, its transcript beside it.
  func placeReplays(_ info: WrappaTestSupport.JSONValue, in copy: URL) throws {
    guard case .object(let replays)? = info["replay"] else { return }
    let manager = FileManager.default
    for case (let path, .string(let transcript)) in replays {
      let destination = copy.appending(path: path)
      try manager.createDirectory(
        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      // A hard link where it can be, not a copy: a new copy's first run waits for macOS
      // to check it, which can take longer than a case's one-second time limit.
      do {
        try manager.linkItem(at: try testHandlerProgram(), to: destination)
      } catch {
        try manager.copyItem(at: try testHandlerProgram(), to: destination)
      }
      try manager.copyItem(
        at: copy.appending(path: transcript),
        to: URL(fileURLWithPath: destination.path(percentEncoded: false) + ".replay.jsonl"))
    }
  }

  /// An ask's `before`: `copy`, then `handler-gone`.
  func doBefore(_ before: [String: WrappaTestSupport.JSONValue], in copy: URL) async throws {
    if case .object(let copies)? = before["copy"] {
      for case (let path, .string(let source)) in copies {
        let destination = copy.appending(path: path)
        let attributes = try FileManager.default.attributesOfItem(
          atPath: destination.path(percentEncoded: false))
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: copy.appending(path: source), to: destination)
        // Its modification time moved on, as `touch` moves it, so a fingerprint sees it.
        let moved = (attributes[.modificationDate] as? Date ?? Date()).addingTimeInterval(10)
        try FileManager.default.setAttributes(
          [.modificationDate: moved], ofItemAtPath: destination.path(percentEncoded: false))
      }
    }
    if before["handler-gone"] == .bool(true) {
      let deadline = ContinuousClock.now + .seconds(30)
      while !leftovers(of: copy).isEmpty {
        guard ContinuousClock.now < deadline else {
          Issue.record("a handler from \(copy.path) is still running after 30 s")
          return
        }
        try await Task.sleep(for: .milliseconds(20))
      }
    }
  }

  func registration(_ info: WrappaTestSupport.JSONValue, in copy: URL) throws
    -> HandlerRegistration
  {
    guard case .string(let path)? = info["register"]?["path"] else {
      throw HandlerDriverError.failed("\(original.name): no register.path")
    }
    return HandlerRegistration(
      path: path, checksum: info["register"]?["checksum"]?.stringValue, folder: copy)
  }
}

/// A `REGISTER`'s path and `--checksum`, and the folder of the file that wrote it.
struct HandlerRegistration: Sendable {
  var path: String
  var checksum: String?
  var folder: URL
}

/// The processes running from a folder (its path in their arguments).
func leftovers(of folder: URL) -> [Int32] {
  guard
    let result = try? runProgram(
      "/usr/bin/pgrep", ["-f", folder.resolvingSymlinksInPath().path(percentEncoded: false)])
  else { return [] }
  return result.output.split(separator: "\n").compactMap { Int32($0) }
}

func killLeftovers(of folder: URL) {
  for pid in leftovers(of: folder) { kill(pid, SIGKILL) }
}

/// `Configuration.log`'s entries, as `log.json` states them.
final class LogLines: @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [LogEntry] = []

  func append(_ entry: LogEntry) { lock.withLock { entries.append(entry) } }

  var json: [WrappaTestSupport.JSONValue] {
    lock.withLock { entries }.map { entry in
      .object([
        "level": .string("\(entry.level)"), "category": .string(entry.category),
        "message": .string(entry.message),
      ])
    }
  }
}
