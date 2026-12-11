#if M5G_PENDING
  import Foundation
  import Testing
  import WrappaExtensionKit
  import WrappaTestHandlerTypes
  import WrappaTestSupport

  @testable import Wrappa

  /// A caller's own kit types answering the asking actions in wrappa's process, when the
  /// program's revision is theirs; the program always started, for its `hello`, and sent
  /// the rest.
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

    /// A folder with a Wrappfile registering MARK to `bin/kit`, the test handler, and a
    /// `Wrappa` answering `inProcess`'s types, its log kept.
    struct Case {
      let folder: URL
      let wrappa: Wrappa
      let log = LogLines()
      var request: BuildRequest

      /// `replay`, the transcript the program plays; without it, the program serves the
      /// kit types.
      init(inProcess: [any WrappaHandler.Type], replay: String? = nil) throws {
        folder = try temporaryFolder("in-process")
        try """
        APP --default-id=com.example.in-process
        REGISTER INSTRUCTION MARK bin/kit
        MARK notes.txt
        LAUNCH /usr/bin/true

        """.write(to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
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
    }

    @Test func askingActionsAreAnsweredInProcessWhenTheRevisionsMatch() async throws {
      // The program only says hello, with the revision MARK has, and is asked nothing.
      let test = try Case(
        inProcess: [Mark.self],
        replay: """
          {"→": {"type": "hello"}}
          {"←": {"type": "hello", "protocol": "wrappa-extension/1", "revision": "test-handler-1"}}
          {"→end": true}

          """)
      defer { test.cleanUp() }
      let plan = try await test.wrappa.plan(test.request)
      #expect("\(plan.json)".contains("mark notes.txt"))
      let deadline = ContinuousClock.now + .seconds(60)
      while !test.handlerLines.contains(where: { $0.contains("replay: done") }),
        ContinuousClock.now < deadline
      {
        try await Task.sleep(for: .milliseconds(50))
      }
      #expect(
        test.handlerLines.contains { $0.contains("replay: done") },
        "\(test.handlerLines.joined(separator: "\n"))")
      #expect(!test.handlerLines.contains { $0.contains("replay: mismatch") })
    }

    @Test func aTypeOfAnotherRevisionIsPassedOver() async throws {
      let test = try Case(inProcess: [OlderMark.self])
      defer { test.cleanUp() }
      let plan = try await test.wrappa.plan(test.request)
      #expect("\(plan.json)".contains("mark notes.txt"))
      #expect(!"\(plan.json)".contains("an older mark"))
    }

    @Test func executeIsSentToTheProgram() async throws {
      var test = try Case(inProcess: [Mark.self])
      defer { test.cleanUp() }
      let app = test.folder.appending(path: "Out/Marked.app", directoryHint: .isDirectory)
      test.request.destination = .init(app)
      _ = try await test.wrappa.build(test.request)
      #expect(
        (try? String(contentsOf: app.appending(path: "Contents/notes.txt"), encoding: .utf8))
          == "marked")
    }
  }
#endif
