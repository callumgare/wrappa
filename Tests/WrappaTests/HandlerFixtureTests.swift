import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

// The handlers/ runner (Tests/Fixtures/README.md, under `handlers/`). It's written against
// what the M5 plan names for M5a (`HandlerImplementation`, the `HandlerAsking` the planner
// asks through, the kit's `HandlerServer`), which doesn't exist yet, so it's inside
// `#if M5A_PENDING`, and every `handlers/` case is pending: take the `#if` off as M5a lands,
// adjusting a call to the API as built, never an expectation. The calls marked `M5a:` are
// the ones to adjust.
#if M5A_PENDING
  import WrappaExtensionKit
  import WrappaTestHandlerTypes

  /// Spec-first cases for executable handlers and the extension protocol: what wrappa sends
  /// a handler, and concludes from what it answers (`"do": "ask"`), and what the kit
  /// answers (`"do": "kit"`), each case citing its requirement.
  @Suite struct HandlerFixtureTests {
    @Test(arguments: try readyFixtures(in: "handlers"))
    func handlersAsTheSpecSays(fixture original: FixtureCase) async throws {
      let info = try WrappaTestSupport.JSONValue(
        data: Data(contentsOf: original.file("case.json")))
      switch info["do"] {
      case .string("ask")?: try await HandlerAskCase(original: original).run()
      case .string("kit")?: try await HandlerKitCase(original: original, info: info).run()
      default: Issue.record("\(original.name): `do` is ask or kit")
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
      // `$HANDLER` is for the Wrappfile cases M5b on add, replaced in their files.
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
        if let seconds = info["handler-time-limit"]?.numberValue {
          // M5a: the time limits a debug build reads from WRAPPA_TEST_HANDLER_TIMEOUT, given
          // to this Wrappa alone, so cases running at once don't shorten each other's.
          wrappa = try wrappa.withHandlerTimeLimit(.seconds(seconds))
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
        try manager.copyItem(at: try testHandlerProgram(), to: destination)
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

  /// A `"do": "kit"` case: the exchange played with the test handler's kit types, as a
  /// program and in-process, matching the same lines either way.
  struct HandlerKitCase {
    let original: FixtureCase
    let info: WrappaTestSupport.JSONValue

    func run() async throws {
      let work = try temporaryFolder("kit")
      defer { FixtureTree.remove(work) }
      for folder in ["tree", "temp"] {
        try FileManager.default.createDirectory(
          at: work.appending(path: folder), withIntermediateDirectories: true)
      }
      let placeholders = ["$WORK": work.path(percentEncoded: false).trimmingSuffix("/")]
      let exchange = try Exchange.read(original.file("exchange.jsonl"))
        .map { $0.replacing(placeholders) }
      var transports = ["program", "in-process"]
      if case .array(let given)? = info["transports"] { transports = given.strings }

      if transports.contains("program") {
        let handler = try HandlerDriver(
          program: try testHandlerProgram().path(percentEncoded: false))
        let difference = try handler.play(exchange)
        #expect(difference == nil, "as a program: \(difference!)\n\(handler.standardError)")
        if case .string(let status)? = info["exit-status"] {
          #expect(handler.waitForExit() == status, "\(handler.standardError)")
        }
      }
      if transports.contains("in-process") {
        // M5a: the kit's HandlerServer serving the same types directly (D5), with a peer
        // that answers the handler's own requests from the exchange.
        let difference = try await InProcessExchange(program: TestHandlerProgram.self)
          .play(exchange)
        #expect(difference == nil, "in-process: \(difference!)")
      }
    }
  }

  /// Plays an exchange with `HandlerServer` in-process, as `HandlerDriver.play` does with
  /// a program: `hello` given to its handshake, requests to it, the handler's own requests
  /// matched against the exchange's `←` lines and answered from its `→` lines.
  struct InProcessExchange {
    let program: any WrappaHandlerProgram.Type

    func play(_ exchange: [WrappaTestSupport.JSONValue]) async throws -> String? {
      // M5a: a server and a peer whose sent messages come back as lines, so the exchange
      // reads the same as over descriptor 3.
      let channel = InProcessChannel(server: HandlerServer(program: program))
      var captures: [String: WrappaTestSupport.JSONValue] = [:]
      for (index, line) in exchange.enumerated() {
        if let message = line["→"] {
          try await channel.send(Exchange.replacingRefs(message, captures))
        } else if let pattern = line["←"] {
          guard let message = try await channel.receive() else {
            return "line \(index + 1): nothing more came; expected \(pattern)"
          }
          let expected = Exchange.capturing(pattern, from: message, into: &captures)
          if let difference = JSONSubset.difference(
            expected: Exchange.replacingRefs(expected, captures), actual: message)
          {
            return "line \(index + 1): \(difference); got \(message)"
          }
        } else if line["→end"] != nil {
          await channel.close()
        }
      }
      return nil
    }
  }

  extension WrappaTestSupport.JSONValue {
    var stringValue: String? { if case .string(let text) = self { text } else { nil } }
    var numberValue: Double? { if case .number(let number) = self { number } else { nil } }
    var strings: [String] {
      if case .array(let items) = self { items.compactMap(\.stringValue) } else { [] }
    }
  }

  extension String {
    fileprivate func trimmingSuffix(_ suffix: String) -> String {
      hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
    }
  }
#endif
