import Foundation
import Testing
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// A module's tools through the Swift API: listed without its params, run with them,
/// what's given checked against the signature first, the value against `returns`.
/// @see docs/swift-api.md § "Modules' tools"
@Suite struct ModuleToolTests {
  /// A module of its own folder: its file, `module.wrappfile`, registering its tools to
  /// `bin/tools`, a rules script answering by `rules`.
  struct Module {
    let folder: URL
    var file: URL { folder.appending(path: "module.wrappfile") }
    /// Where a run that reached the tool leaves its mark: beside the module, outside the
    /// tool's temp, as a tool runs unsandboxed.
    var ran: URL { folder.appending(path: "ran") }
    var reference: ModuleReference { .path(file, access: .init(paths: [folder])) }

    init(_ wrappfile: String, rules: String) throws {
      folder = try temporaryFolder("module-tool")
      try wrappfile.write(to: file, atomically: true, encoding: .utf8)
      let rulesFile = folder.appending(path: "tools.rules.json")
      try rules.write(to: rulesFile, atomically: true, encoding: .utf8)
      try HandlerUses.writeRulesScript(
        at: folder.appending(path: "bin/tools"), rules: rulesFile, placeholders: [:])
      try "notes".write(
        to: folder.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
    }

    func cleanUp() {
      killLeftovers(of: folder)
      FixtureTree.remove(folder)
    }

    var wasRun: Bool { FileManager.default.fileExists(atPath: ran.path(percentEncoded: false)) }
  }

  static let wrappfile = """
    PARAM account
    PARAM region --default=au
    REGISTER TOOL echo bin/tools
    REGISTER TOOL sweep bin/tools

    """

  /// The signatures: `echo` takes `--shout` (bool), `--count` (an integer) and a path,
  /// and returns text; `sweep` takes nothing, and returns a list.
  static let signatures = #"""
    {"when": {"action": "signature", "name": "echo"},
     "answer": {"signature": {
       "options": {"type": "object", "properties": {"shout": {"type": "boolean", "default": false}, "count": {"type": "integer"}}, "additionalProperties": false},
       "arguments": {"type": "array", "prefixItems": [{"type": "string", "format": "wrappa:host-relative-path"}], "minItems": 1, "maxItems": 1},
       "returns": {"type": "string"}}}},
    {"when": {"action": "signature", "name": "sweep"},
     "answer": {"signature": {
       "options": {"type": "object", "properties": {}, "additionalProperties": false},
       "arguments": {"type": "array", "maxItems": 0},
       "returns": {"type": "array"}}}}
    """#

  /// Rules with the signatures and a `run` rule, which marks the module's folder.
  static func rules(run when: String, answer: String) -> String {
    """
    [\(signatures),
     {"when": \(when),
      "do": [{"sh": "printf ran > \\"$(dirname \\"$(dirname \\"$SCRIPT_PATH\\")\\")/ran\\""}],
      "answer": \(answer)}]
    """
  }

  static func wrappa() throws -> (Wrappa, URL) {
    let caches = try temporaryFolder("module-tool-caches")
    var configuration = Configuration(
      caches: .isolated(at: caches), resourceFolder: try builtProductsFolder())
    configuration.roots = try fixtureRoots(under: caches.appending(path: "roots"))
    return (try Wrappa(configuration: configuration).withHelloTimeLimit(.seconds(60)), caches)
  }

  /// The error a call threw, as a `WrappaError`.
  static func failure(_ call: () async throws -> Void) async -> WrappaError? {
    do {
      try await call()
      return nil
    } catch let error as WrappaError {
      return error
    } catch {
      Issue.record("not a WrappaError: \(error)")
      return nil
    }
  }

  /// @see docs/extensions/extension-points.md § "REGISTER TOOL" - listing a module's tools needs none of its params
  /// @see docs/cli.md § "wrappa module" - listing the tools and a tool's --help need none, as which tools a module has never depends on a value
  @Test func aModulesToolsAreListedWithoutItsParams() async throws {
    let module = try Module(
      Self.wrappfile, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": ""}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let tools = try await wrappa.modules.tools(of: module.reference)
    #expect(tools.map(\.name) == ["echo", "sweep"])
    #expect(tools.first?.returns == .object(["type": .string("string")]))
    #expect(tools.first?.options["properties"]?["shout"] != nil)
    #expect(!module.wasRun)
  }

  /// @see docs/extensions/extension-protocol.md § "Tools" - params are the module's params, an object with each by its name, as given or, left out, its default
  /// @see docs/extensions/extension-protocol.md § "Tools" - a path among its arguments or options is absolute
  /// @see docs/isolation.md § "Tools"
  @Test func aToolIsRunWithWhatItWasGiven() async throws {
    let module = try Module(
      Self.wrappfile,
      rules: Self.rules(
        run: """
          {"action": "run", "phase": "tool", "name": "echo", "provider": "tool",
           "options": [{"name": "shout"}], "arguments": [{"$matches": "^/.*/notes\\\\.txt$"}],
           "params": {"account": "alice", "region": "au"}, "temp": {"$matches": "^/"}}
          """, answer: #"{"value": "done"}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let value = try await wrappa.modules.runTool(
      "echo", of: module.reference, params: ["account": "alice"],
      arguments: [.hostRelativePath(module.folder.appending(path: "notes.txt"))],
      options: ["shout": .value(.bool(true))])
    #expect(value == .string("done"))
    // Its mark beside the module: it ran, and unsandboxed.
    #expect(module.wasRun)
  }

  /// @see docs/extensions/extension-protocol.md § "Tools" - its value is checked against returns, and one that doesn't match is an error naming the tool
  @Test func aValueThatDoesntMatchReturnsFailsNamingTheTool() async throws {
    let module = try Module(
      Self.wrappfile, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": 3}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "echo", of: module.reference, params: ["account": "alice"],
        arguments: [.hostRelativePath(module.folder.appending(path: "notes.txt"))],
        options: [:])
    }
    #expect(error?.code == .toolFailed)
    #expect(error?.summary.contains("echo") == true, "\(error?.summary ?? "")")
  }

  /// @see docs/extensions/extension-protocol.md § "The actions" - a tool's run answers value, or error
  @Test func aToolsErrorFailsIt() async throws {
    let module = try Module(
      Self.wrappfile,
      rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"error": "no such app"}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "sweep", of: module.reference, params: ["account": "alice"], arguments: [], options: [:])
    }
    #expect(error?.code == .toolFailed)
    #expect(error?.summary.contains("no such app") == true, "\(error?.summary ?? "")")
  }

  /// @see docs/extensions/extension-protocol.md § "Tools" - run is sent once, with what the person or caller gave, checked against the signature
  /// @see docs/cli.md § "wrappa module" - running a tool needs every param without a default
  @Test(
    arguments: [
      // An option it doesn't have.
      (["account": "alice"], ["whisper": .text("x")], 1),
      // An argument too few.
      (["account": "alice"], [:], 0),
      // An option of another kind.
      (["account": "alice"], ["count": .text("many")], 1),
      // A param without a default not given.
      ([:], [:], 1),
      // A param the module doesn't declare.
      (["account": "alice", "colour": "red"], [:], 1),
    ] as [([String: BuildRequest.InputValue], [String: BuildRequest.InputValue], Int)])
  func whatItCantTakeIsRefusedBeforeItRuns(
    params: [String: BuildRequest.InputValue], options: [String: BuildRequest.InputValue],
    argumentCount: Int
  ) async throws {
    let module = try Module(
      Self.wrappfile, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": ""}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "echo", of: module.reference, params: params,
        arguments: Array(
          repeating: .hostRelativePath(module.folder.appending(path: "notes.txt")),
          count: argumentCount),
        options: options)
    }
    #expect(error?.code == .invalidRequest, "\(error?.summary ?? "")")
    #expect(!module.wasRun)
  }

  /// @see docs/cli.md § "wrappa module" - params are read by kind as --input reads one
  @Test func aParamOfTheWrongKindIsOneProblemNamingThePARAM() async throws {
    let module = try Module(
      """
      PARAM count --kind=integer
      REGISTER TOOL sweep bin/tools

      """, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": []}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "sweep", of: module.reference, params: ["count": .text("many")], arguments: [],
        options: [:])
    }
    #expect(error?.code == .invalidRequest, "\(error?.summary ?? "")")
    #expect(error?.problems.map(\.check) == ["wrong-kind"], "\(error?.summary ?? "")")
    #expect(error?.summary.contains("PARAM count") == true, "\(error?.summary ?? "")")
    #expect(error?.summary.contains("INPUT") == false, "\(error?.summary ?? "")")
    #expect(!module.wasRun)
  }

  /// What's wrong with the module's own PARAM line is the module's problem, not the
  /// caller's, whatever's given.
  @Test(arguments: [[:], ["count": .text("3")]] as [[String: BuildRequest.InputValue]])
  func aParamsBadDefaultIsTheModulesProblem(params: [String: BuildRequest.InputValue])
    async throws
  {
    let module = try Module(
      """
      PARAM count --kind=integer --default=many
      REGISTER TOOL sweep bin/tools

      """, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": []}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "sweep", of: module.reference, params: params, arguments: [], options: [:])
    }
    #expect(error?.code == .problems, "\(error?.summary ?? "")")
    #expect(error?.problems.isEmpty == false)
    let listing = await Self.failure { _ = try await wrappa.modules.tools(of: module.reference) }
    #expect(listing?.code == .problems, "\(listing?.summary ?? "")")
    #expect(!module.wasRun)
  }

  /// @see docs/extensions/extension-points.md § "REGISTER TOOL" - <name> is registered as an instruction's is
  @Test func aToolIsFoundByItsNameInAnyCase() async throws {
    let module = try Module(
      Self.wrappfile,
      rules: Self.rules(run: #"{"action": "run", "name": "sweep"}"#, answer: #"{"value": []}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let value = try await wrappa.modules.runTool(
      "SWEEP", of: module.reference, params: ["account": "alice"], arguments: [], options: [:])
    #expect(value == .array([]))
    #expect(module.wasRun)
  }

  /// @see docs/extensions/extension-points.md § "REGISTER TOOL" - <name> is read only after wrappa module and the module
  @Test func aToolTheModuleDoesntHaveIsRefused() async throws {
    let module = try Module(
      Self.wrappfile, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": ""}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "frobnicate", of: module.reference, params: ["account": "alice"], arguments: [],
        options: [:])
    }
    #expect(error?.code == .invalidRequest)
    #expect(error?.summary.contains("frobnicate") == true, "\(error?.summary ?? "")")
  }

  /// @see docs/extensions/extension-points.md § "REGISTER TOOL" - one registered anywhere else (a stage, a block) fails lint
  @Test func aModuleWithProblemsFails() async throws {
    let module = try Module(
      """
      REGISTER TOOL echo bin/tools
      STAGE helpers
        REGISTER TOOL sweep bin/tools
      END

      """, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": ""}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure { _ = try await wrappa.modules.tools(of: module.reference) }
    #expect(error?.code == .problems)
    #expect(error?.problems.map(\.check) == ["wrong-context"])
  }

  /// @see docs/swift-api.md § "Modules' tools" - a module by path may be given access, so a tool registered without --checksum can run
  @Test func aHandlerNotAllowedIsAProblem() async throws {
    let module = try Module(
      Self.wrappfile, rules: Self.rules(run: #"{"action": "run"}"#, answer: #"{"value": ""}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.tools(of: .path(module.file))
    }
    #expect(error?.code == .problems, "\(error?.summary ?? "")")
  }

  /// @see docs/cli.md § "wrappa module" - what follows the tool is parsed by its signature: an option is --<name>=<value>, a bool given bare; a value read by its kind; a path made absolute from the current directory
  @Test func aCommandLineIsParsedByTheSignature() async throws {
    let module = try Module(
      Self.wrappfile,
      rules: Self.rules(
        run: """
          {"action": "run", "name": "echo",
           "options": [{"name": "count", "value": 3}, {"name": "shout"}],
           "arguments": [{"$matches": "^/.*/notes\\\\.txt$"}]}
          """, answer: #"{"value": "parsed"}"#))
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let value = try await wrappa.modules.runTool(
      "echo", of: module.reference, params: ["account": "alice"],
      commandLine: ["--count=3", "--shout", "notes.txt"], currentFolder: module.folder)
    #expect(value == .string("parsed"))
    let error = await Self.failure {
      _ = try await wrappa.modules.runTool(
        "echo", of: module.reference, params: ["account": "alice"],
        commandLine: ["--shout=maybe", "notes.txt"], currentFolder: module.folder)
    }
    #expect(error?.code == .invalidRequest)
  }

  /// @see docs/extensions/extension-protocol.md § "Tools" - a path among its arguments or options is absolute
  @Test func aPathInAListOrAnObjectIsMadeAbsolute() async throws {
    let module = try Module(
      """
      REGISTER TOOL paths bin/tools

      """,
      rules: #"""
        [{"when": {"action": "signature", "name": "paths"},
          "answer": {"signature": {
            "options": {"type": "object", "properties": {"where": {"type": "object", "properties": {"file": {"type": "string", "format": "wrappa:host-relative-path"}, "note": {"type": "string"}}}}, "additionalProperties": false},
            "arguments": {"type": "array", "prefixItems": [{"type": "array", "items": {"type": "string", "format": "wrappa:host-relative-path"}}], "minItems": 1, "maxItems": 1},
            "returns": {"type": "string"}}}},
         {"when": {"action": "run", "name": "paths",
                   "options": [{"name": "where", "value": {"file": {"$matches": "^/.+/notes\\.txt$"}, "note": "notes.txt"}}],
                   "arguments": [[{"$matches": "^/.+/notes\\.txt$"}, {"$matches": "^/.+/sub/other\\.txt$"}]]},
          "answer": {"value": "absolute"}},
         {"when": {"action": "run"}, "answer": {"error": "a path wasn't made absolute"}}]
        """#)
    defer { module.cleanUp() }
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let value = try await wrappa.modules.runTool(
      "paths", of: module.reference, params: [:],
      commandLine: [
        #"--where={"file": "notes.txt", "note": "notes.txt"}"#,
        #"["notes.txt", "sub/other.txt"]"#,
      ], currentFolder: module.folder)
    #expect(value == .string("absolute"))
  }

  /// @see docs/modules/overview.md § "Core modules"
  @Test func aCoreModuleThisWrappaDoesntHaveIsAProblem() async throws {
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure { _ = try await wrappa.modules.tools(of: .core("wine")) }
    #expect(error?.code == .problems)
    #expect(error?.problems.map(\.check) == ["unknown-module"])
    #expect(error?.summary.contains("wine") == true, "\(error?.summary ?? "")")
  }

  /// @see docs/modules/overview.md § "Importing" - a file starts with ./, ../ or /
  @Test func aCoreModulesNameThatLooksLikeAFileSaysHowAFileIsWritten() async throws {
    let (wrappa, caches) = try Self.wrappa()
    defer { FixtureTree.remove(caches) }
    let error = await Self.failure {
      _ = try await wrappa.modules.tools(of: .core("m.wrappfile"))
    }
    #expect(error?.problems.map(\.check) == ["unknown-module"])
    #expect(
      error?.summary.contains("a module's file is written ./m.wrappfile") == true,
      "\(error?.summary ?? "")")
  }
}
