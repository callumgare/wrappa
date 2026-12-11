import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestHandlerTypes
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// A caller's own kit types answering the asking actions in wrappa's process, when the
/// program's revision is theirs and its `hello` lists them; the program always started,
/// for its `hello`, and sent the rest.
/// @see docs/swift-api.md § "In-process handlers"
@Suite struct InProcessHandlerTests {
  /// The test handler's instruction, but another revision: what it would plan shows it was
  /// asked.
  struct OlderMark: WrappaInstruction {
    static let keyword = "MARK"
    static let usableIn: Set<Use> = [.build]
    static let revision: String? = "test-handler-0"

    @Argument(name: "file", kind: .text(.wrappRelativePath)) var file: String

    init() {}

    func body(_ step: any StepContext) async throws {
      try await step.work("an older mark") {}
    }
  }

  /// A command runner the program doesn't serve, though it gives the program's revision:
  /// what it would plan shows it was asked.
  struct ImpostorRunner: WrappaCommandRunner {
    static let revision: String? = "test-handler-1"

    func resolve(_ command: JSONValue, context: RequestContext) async throws
      -> CommandResolution
    {
      command.stringValue?.hasPrefix("shout ") == true ? .rewrite("echo impostor") : .notMine
    }

    func body(_ step: any StepContext, running run: CommandUse) async throws {}
  }

  /// The instruction MARK, declaring a download of a file of the Mac's no case allows.
  struct ReadsElsewhere: WrappaInstruction {
    static let keyword = "MARK"
    static let usableIn: Set<Use> = [.build]
    static let revision: String? = "test-handler-1"

    @Argument(name: "file", kind: .text(.wrappRelativePath)) var file: String

    init() {}

    func body(_ step: any StepContext) async throws {
      _ = try await step.download("/private/etc/hosts", checksum: nil)
      try await step.work("read the hosts") {}
    }
  }

  /// A folder with a Wrappfile registering handlers to `bin/kit`, the test handler, and a
  /// `Wrappa` answering `inProcess`'s types, its log kept.
  struct Case {
    /// The Wrappfile most cases use: MARK, registered to the program.
    static let marking = """
      APP --default-id=com.example.in-process
      REGISTER INSTRUCTION MARK bin/kit
      RUN /bin/mkdir -p Resources
      MARK Resources/notes.txt
      LAUNCH /usr/bin/true

      """

    let folder: URL
    let wrappa: Wrappa
    let log = LogLines()
    var request: BuildRequest

    /// `replay`, the transcript the program plays; without it, the program serves the
    /// kit types.
    init(inProcess: [any WrappaHandler.Type], replay: String? = nil, wrappfile: String = marking)
      throws
    {
      folder = try temporaryFolder("in-process")
      try wrappfile.write(
        to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
      let program = folder.appending(path: "bin/kit")
      try FileManager.default.createDirectory(
        at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
      do {
        try FileManager.default.linkItem(at: try testHandlerProgram(), to: program)
      } catch {
        try FileManager.default.copyItem(at: try testHandlerProgram(), to: program)
      }
      if let replay {
        try replay.write(
          to: URL(fileURLWithPath: program.path(percentEncoded: false) + ".replay.jsonl"),
          atomically: true, encoding: .utf8)
      }
      var configuration = Configuration(
        caches: .isolated(at: folder.appending(path: "caches")),
        resourceFolder: try builtProductsFolder(), log: { [log] in log.append($0) },
        inProcess: inProcess)
      configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
      configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
      wrappa = try Wrappa(configuration: configuration).withHelloTimeLimit(.seconds(60))
      request = BuildRequest(wrappfile: folder.appending(path: "Wrappfile"))
      request.access.paths = [folder]
    }

    func cleanUp() {
      killLeftovers(of: folder)
      FixtureTree.remove(folder)
    }

    /// The handler's lines in the log.
    var handlerLines: [String] {
      log.json.compactMap { line in
        guard line["category"] == .string("handlers") else { return nil }
        return line["message"]?.stringValue
      }
    }

    /// Waits for the replay to log a line containing `text`, for up to a minute.
    func waitForHandlerLine(containing text: String) async throws {
      let deadline = ContinuousClock.now + .seconds(60)
      while !handlerLines.contains(where: { $0.contains(text) }), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
      }
    }
  }

  @Test func askingActionsAreAnsweredInProcessWhenTheRevisionsMatch() async throws {
    // The program only says hello, with the revision MARK has and MARK among what it
    // serves, and is asked nothing.
    let test = try Case(
      inProcess: [Mark.self],
      replay: """
        {"→": {"type": "hello"}}
        {"←": {"type": "hello", "protocol": "wrappa-extension/1", "revision": "test-handler-1", "serves": [{"provider": "instruction", "name": "MARK", "type": "WrappaTestHandlerTypes.Mark"}]}}
        {"→end": true}

        """)
    defer { test.cleanUp() }
    let plan = try await test.wrappa.plan(test.request)
    #expect("\(plan.json)".contains("mark Resources/notes.txt"))
    try await test.waitForHandlerLine(containing: "replay: done")
    #expect(
      test.handlerLines.contains { $0.contains("replay: done") },
      "\(test.handlerLines.joined(separator: "\n"))")
    #expect(!test.handlerLines.contains { $0.contains("replay: mismatch") })
  }

  /// @see docs/extensions/extension-protocol.md § "The handshake" - `serves`
  @Test func aProgramThatListsNoTypesIsNeverAnsweredFor() async throws {
    // The same revision, but nothing listed: the program is asked MARK's signature,
    // which this transcript doesn't expect.
    let test = try Case(
      inProcess: [Mark.self],
      replay: """
        {"→": {"type": "hello"}}
        {"←": {"type": "hello", "protocol": "wrappa-extension/1", "revision": "test-handler-1"}}
        {"→end": true}

        """)
    defer { test.cleanUp() }
    await #expect(throws: (any Error).self) { _ = try await test.wrappa.plan(test.request) }
    try await test.waitForHandlerLine(containing: "replay: mismatch")
    #expect(
      test.handlerLines.contains { $0.contains("replay: mismatch") },
      "\(test.handlerLines.joined(separator: "\n"))")
  }

  /// @see docs/swift-api.md § "In-process handlers" - wrappa checks what they declare
  @Test func whatAnInProcessAnswerDeclaresIsCheckedAgainstAccess() async throws {
    let identity = String(reflecting: ReadsElsewhere.self)
    let test = try Case(
      inProcess: [ReadsElsewhere.self],
      replay: """
        {"→": {"type": "hello"}}
        {"←": {"type": "hello", "protocol": "wrappa-extension/1", "revision": "test-handler-1", "serves": [{"provider": "instruction", "name": "MARK", "type": "\(identity)"}]}}
        {"→end": true}

        """)
    defer { test.cleanUp() }
    do {
      _ = try await test.wrappa.plan(test.request)
      Issue.record("planned a download of a file nothing allows")
    } catch let error as WrappaError {
      #expect(
        error.problems.contains {
          $0.check == "path-not-allowed" && $0.message.contains("/etc/hosts")
        }, "\(error)")
    }
    // Answered in-process: the program was asked nothing but its hello.
    try await test.waitForHandlerLine(containing: "replay: done")
    #expect(!test.handlerLines.contains { $0.contains("replay: mismatch") })
  }

  @Test func aTypeOfAnotherRevisionIsPassedOver() async throws {
    let test = try Case(inProcess: [OlderMark.self])
    defer { test.cleanUp() }
    let plan = try await test.wrappa.plan(test.request)
    #expect("\(plan.json)".contains("mark Resources/notes.txt"))
    #expect(!"\(plan.json)".contains("an older mark"))
  }

  /// A command runner registers no name, so only the program's `hello` can say whether
  /// it's the type a caller gave.
  /// @see docs/extensions/extension-protocol.md § "The handshake" - `serves`
  @Test func aTypeTheProgramDoesntServeIsPassedOverThoughItsRevisionMatches() async throws {
    let test = try Case(
      inProcess: [ImpostorRunner.self],
      wrappfile: """
        APP --default-id=com.example.in-process
        REGISTER COMMAND-RUNNER bin/kit
        RUN shout hello
        LAUNCH /usr/bin/true

        """)
    defer { test.cleanUp() }
    let plan = try await test.wrappa.plan(test.request)
    #expect("\(plan.json)".contains("echo HELLO"), "\(plan.json)")
    #expect(!"\(plan.json)".contains("impostor"))
  }

  @Test func executeIsSentToTheProgram() async throws {
    // The instruction writes the name of the process that runs its work: the program's,
    // `kit`, not the test's, though the type itself answered describe in-process.
    var test = try Case(inProcess: [Mark.self])
    defer { test.cleanUp() }
    let app = test.folder.appending(path: "Out/Marked.app", directoryHint: .isDirectory)
    test.request.destination = .init(app)
    _ = try await test.wrappa.build(test.request)
    #expect(ProcessInfo.processInfo.processName != "kit")
    #expect(
      (try? String(contentsOf: app.appending(path: "Contents/Resources/notes.txt"), encoding: .utf8))
        == "marked by kit")
  }
}
