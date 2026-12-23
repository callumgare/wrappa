import Foundation
import Testing
@_spi(Testing) import Wrappa
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaTestSupport

/// A core module's handlers served in-process, by `CoreHandlerSession`, as the builder,
/// the launcher and `wrappa module` serve them.
@Suite(.timeLimit(.minutes(2))) struct CoreHandlerSessionTests {
  /// A core handler that never answers in time fails at its limit, as a program does,
  /// though its work ignores being cancelled: the caller doesn't wait for it.
  /// @see docs/extensions/protocol/messages.md § "Processes" - an asking action has a time limit
  @Test func anAskingActionThatNeverAnswersFailsAtItsLimit() async throws {
    let (session, folder) = try Self.session("stalls")
    defer { FixtureTree.remove(folder) }
    let started = ContinuousClock.now
    do {
      _ = try await session.send(
        provider: .instruction, action: "describe", phase: .plan, name: "STALL",
        properties: [
          "options": [], "arguments": [],
          "context": ["used-in": "build", "folder": .string(folder.path(percentEncoded: false))],
        ],
        timeLimit: .milliseconds(300))
      Issue.record("a handler that never answers was answered")
    } catch let failure as HandlerFailure {
      #expect(failure.check == "handler-failed")
      #expect("\(failure)".contains("didn't answer describe within 0.3 s"), "\(failure)")
    }
    #expect(ContinuousClock.now - started < Self.stall / 2)
  }

  /// An `unwatch` the watchable doesn't answer in time fails at its limit too, its watch
  /// ignoring being cancelled.
  /// @see docs/extensions/protocol/actions.md § "Watching" - one that doesn't answer within its time is ended
  @Test func anUnwatchThatNeverAnswersFailsAtItsLimit() async throws {
    let (session, folder) = try Self.session("stalls")
    defer { FixtureTree.remove(folder) }
    let watchID = Locked<String?>(nil)
    let assigned = OneShot()
    let watch = Task {
      do {
        _ = try await session.send(
          provider: .watchable, action: "watch", phase: .build, name: "STALLS",
          properties: [
            "arguments": [],
            "context": ["used-in": "build", "folder": .string(folder.path(percentEncoded: false))],
          ],
          assigned: { id in
            watchID.set(id)
            assigned.fire()
          })
      } catch {
        // A watch that fails before it's assigned isn't waited for; one ended as the test
        // ends is cancelled.
        if !Task.isCancelled { Issue.record("the watch failed: \(error)") }
        assigned.fire()
      }
    }
    defer { watch.cancel() }
    await assigned.wait()
    let started = ContinuousClock.now
    do {
      _ = try await session.send(
        provider: .watchable, action: "unwatch", phase: .build, name: "STALLS",
        properties: ["watch": .string(try #require(watchID.get()))],
        timeLimit: .milliseconds(300))
      Issue.record("an unwatch its watchable never answers was answered")
    } catch let failure as HandlerFailure {
      #expect("\(failure)".contains("didn't answer unwatch within 0.3 s"), "\(failure)")
    }
    #expect(ContinuousClock.now - started < Self.stall / 2)
  }

  // MARK: Held to its needs

  /// A core watchable's watch reaches only what its watchable declares it needs: testcore's
  /// REACHES declares `true` alone, so asking for `true` is allowed and `cp` refused.
  /// @see docs/internals/sandbox-and-processes.md § "Core modules" - what their watching reaches is held to their watchable's needs
  @Test func aCoreWatchIsHeldToItsWatchablesNeeds() async throws {
    let (session, folder) = try Self.session("testcore", handlers: Testcore.source.handlers)
    defer { FixtureTree.remove(folder) }
    let triggers = Locked<[String]>([])
    let triggered = OneShot()
    let responder = TriggerResponder { data in
      triggers.update { $0.append(data["program"]?.stringValue ?? "") }
      triggered.fire()
    }
    let context: WrappaExtensionKit.JSONValue = [
      "used-in": "build", "folder": .string(folder.path(percentEncoded: false)),
    ]
    let refused = try await session.send(
      provider: .watchable, action: "watch", phase: .build, name: "REACHES",
      properties: ["arguments": ["cp"], "context": context], responder: responder)
    #expect(refused.error?.contains("didn't declare") == true, "\(refused.response)")
    #expect(triggers.get() == [])

    let watchID = Locked<String?>(nil)
    let watch = Task {
      try await session.send(
        provider: .watchable, action: "watch", phase: .build, name: "REACHES",
        properties: ["arguments": ["true"], "context": context], responder: responder,
        assigned: { watchID.set($0) })
    }
    await triggered.wait()
    #expect(triggers.get() == ["true"])
    _ = try await session.send(
      provider: .watchable, action: "unwatch", phase: .build, name: "REACHES",
      properties: ["watch": .string(try #require(watchID.get()))], timeLimit: .seconds(60))
    #expect(try await watch.value.error == nil)
    await session.endChannel()
  }

  /// A core module's work is held to its step's needs as granted: a URL or a program it
  /// didn't declare is refused, as a sandbox would refuse it.
  /// @see docs/internals/sandbox-and-processes.md § "Core modules" - a path of the Mac's, a URL or a program their work asks for that its step didn't declare is refused
  @Test(arguments: [
    (["url": "http://example.com/other"], "network-access"),
    (["program": "cp"], "fs-access"),
  ])
  func undeclaredReachIsRefused(options: [String: String], need: String) async throws {
    let (session, folder) = try Self.session("reach")
    defer { FixtureTree.remove(folder) }
    let answer = try await Self.execute(
      "REACH", session, folder, options: options,
      granted: [
        "fs-access": [["program": "true", "found": "/usr/bin/true"]],
        "network-access": [["url": "http://example.com/declared"]],
      ])
    #expect(answer.error?.contains("didn't declare (\(need))") == true, "\(answer.response)")
    await session.endChannel()
  }

  /// What it declared, it reaches: the declared URL and program.
  @Test func declaredReachIsAllowed() async throws {
    let (session, folder) = try Self.session("reach")
    defer { FixtureTree.remove(folder) }
    let answer = try await Self.execute(
      "REACH", session, folder,
      options: ["url": "http://example.com/declared", "program": "true"],
      granted: [
        "fs-access": [["program": "true", "found": "/usr/bin/true"]],
        "network-access": [["url": "http://example.com/declared"]],
      ])
    #expect(answer.error == nil, "\(answer.response)")
    await session.endChannel()
  }

  /// A store its step may only read is refused a write; one it may write isn't.
  /// @see docs/internals/sandbox-and-processes.md § "Core modules" - a store its stores need doesn't let it write is given to it to read only
  @Test(arguments: [false, true])
  func aStoreGrantedReadOnlyIsRefusedAWrite(writable: Bool) async throws {
    let (session, folder) = try Self.session("reach")
    defer { FixtureTree.remove(folder) }
    var store: [String: WrappaExtensionKit.JSONValue] = [
      "path": "store://cache/things",
      "folder": .string(folder.appending(path: "store").path(percentEncoded: false)),
    ]
    if writable { store["write"] = true }
    let answer = try await Self.execute(
      "REACH", session, folder, options: ["store": "store://cache/things"],
      granted: ["stores": [.object(store)]])
    if writable {
      #expect(answer.error == nil, "\(answer.response)")
    } else {
      #expect(answer.error?.contains("may only read") == true, "\(answer.response)")
    }
    await session.endChannel()
  }

  /// testcore's PEEK --directly reads a path its step declared, itself, in-process.
  /// @see docs/internals/sandbox-and-processes.md § "Core modules" - what they reach outside the tree, they reach through what wrappa gives them
  @Test func aDeclaredReadDirectlyIsAllowed() async throws {
    let (session, folder) = try Self.session("testcore", handlers: Testcore.source.handlers)
    defer { FixtureTree.remove(folder) }
    let source = folder.appending(path: "outside/notes.txt")
    try FileManager.default.createDirectory(
      at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "notes\n".write(to: source, atomically: true, encoding: .utf8)
    let path = source.path(percentEncoded: false)
    let answer = try await Self.execute(
      "PEEK", session, folder, options: ["directly": "true"], arguments: [path, "notes.txt"],
      granted: ["fs-access": [["program": "cp", "found": "/bin/cp"], ["path": .string(path)]]])
    #expect(answer.error == nil, "\(answer.response)")
    let copied = folder.appending(path: "tree/notes.txt")
    #expect((try? String(contentsOf: copied, encoding: .utf8)) == "notes\n")
    await session.endChannel()
  }

  /// Sends an instruction's `execute` at build, its tree `tree` in the folder.
  static func execute(
    _ name: String, _ session: CoreHandlerSession, _ folder: URL, options: [String: String],
    arguments: [String] = [], granted: WrappaExtensionKit.JSONValue
  ) async throws -> HandlerAnswer {
    let tree = folder.appending(path: "tree")
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let given: [WrappaExtensionKit.JSONValue] = options.sorted { $0.key < $1.key }.map {
      ["name": .string($0.key), "value": $0.key == "directly" ? true : .string($0.value)]
    }
    return try await session.send(
      provider: .instruction, action: "execute", phase: .build, name: name,
      properties: [
        "input": [
          "options": .array(given), "arguments": .array(arguments.map { .string($0) }),
          "used-in": "build", "folder": .string(folder.path(percentEncoded: false)),
        ],
        "tree": .string(tree.path(percentEncoded: false)),
        "temp": .string(folder.path(percentEncoded: false)), "granted": granted,
      ], responder: TriggerResponder { _ in })
  }

  /// Once a session has ended (its step cancelled, or done with), its work starts no
  /// program: a cancelled step's work that carries on spawns nothing.
  /// @see docs/extensions/protocol/messages.md § "Processes" - wrappa ends a process when its step is cancelled, and what it started ends with it
  @Test func anEndedSessionStartsNoProgram() async throws {
    let (session, folder) = try Self.session("ended")
    defer { FixtureTree.remove(folder) }
    await session.endChannel()
    let marker = folder.appending(path: "ran")
    await #expect(throws: (any Error).self) {
      _ = try await session.startProgram(
        "/usr/bin/touch", arguments: [marker.path(percentEncoded: false)], environment: [:],
        in: folder)
    }
    await #expect(throws: (any Error).self) {
      _ = try await session.runProgram(
        "/usr/bin/touch", arguments: [marker.path(percentEncoded: false)], environment: [:],
        in: folder)
    }
    #expect(!FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)))
  }

  // MARK: Handlers for these tests

  /// How long the stalling handlers' work ignores being cancelled: long enough that a
  /// request failing at its limit is told from one waiting for the work, however loaded
  /// the Mac is (a loaded run has taken 34 s to resolve a 300 ms limit).
  static let stall: Duration = .seconds(300)

  static func session(
    _ name: String,
    handlers: [any WrappaHandler.Type] = [Stall.self, Stalls.self, Reach.self]
  ) throws -> (CoreHandlerSession, URL) {
    let folder = try temporaryFolder("core-session")
    let set = CoreHandlerSet(
      module: name, path: "./Handlers/", revision: "0000000000000000",
      handlers: handlers)
    let session = try CoreHandlerSession(
      set: set, implementation: .core(set), sandbox: nil, environment: [:], log: { _ in },
      output: nil, temporaryRoot: folder)
    return (session, folder)
  }

  /// Waits for `stall`, however it's cancelled.
  static func ignoringCancellation() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(300)) { continuation.resume() }
    }
  }

  /// STALL: described, it takes `stall` to answer.
  struct Stall: WrappaInstruction {
    static let keyword = "STALL"
    func body(_ step: any StepContext) async throws {
      await CoreHandlerSessionTests.ignoringCancellation()
    }
  }

  /// REACH: in its work, asks its step for a URL (`--url`), a program (`--program`) and a
  /// store to write (`--store`), each when given.
  struct Reach: WrappaInstruction {
    static let keyword = "REACH"
    @Option(name: "url") var url = ""
    @Option(name: "program") var program = ""
    @Option(name: "store") var store = ""
    func body(_ step: any StepContext) async throws {
      let (url, program, store) = (url, program, store)
      try await step.work("reach") {
        if !url.isEmpty { try await step.networkAccess(url, checksum: nil) }
        if !program.isEmpty { try await step.fsAccess(program: program) }
        if !store.isEmpty {
          _ = try await step.store(store, write: true, rebuildOnContentsChange: true)
        }
      }
    }
  }

  /// STALLS: a watchable whose watch takes `stall` to stop once it's unwatched.
  struct Stalls: WrappaWatchable {
    static let keyword = "STALLS"
    func watch(_ watching: Watching) async throws {
      await CoreHandlerSessionTests.ignoringCancellation()
    }
  }
}

/// Answers a core handler's `trigger`s, handing each one's data on; refuses the rest.
struct TriggerResponder: HandlerResponder {
  let triggered: @Sendable ([String: WrappaExtensionKit.JSONValue]) -> Void

  func answer(_ request: HandlerRequest) async throws -> [String: WrappaExtensionKit.JSONValue] {
    guard request.action == "trigger" else {
      throw ExchangeError("these tests answer no \(request.action)")
    }
    triggered(request.properties["data"]?.objectValue ?? [:])
    return ["ok": true]
  }
}

struct ExchangeError: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}

/// Something that happens once, which a test waits for.
final class OneShot: @unchecked Sendable {
  private let lock = NSLock()
  private var fired = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func fire() {
    let waiting = lock.withLock {
      fired = true
      defer { waiters = [] }
      return waiters
    }
    for waiter in waiting { waiter.resume() }
  }

  func wait() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let now = lock.withLock {
        if fired { return true }
        waiters.append(continuation)
        return false
      }
      if now { continuation.resume() }
    }
  }
}
