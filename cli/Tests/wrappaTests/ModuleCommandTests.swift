import Foundation
import Testing

/// `wrappa module`: a module's tools listed, described and run, the command line parsed by
/// each tool's signature, its handler a `/bin/sh` script speaking the protocol.
/// @see docs/cli/module.md § "wrappa module"
@Suite struct ModuleCommandTests {
  /// A module in a folder of its own: `module.wap`, registering `echo`, `count`,
  /// `fail` and `sweep` to `bin/tools`, which writes each `run` request it's sent to
  /// `run.json` beside the module. `echo` takes `--shout` and a path, and returns text;
  /// `count` returns an object; `fail` fails; `sweep` returns a number, though its
  /// signature says text.
  struct Module {
    let folder: URL

    init(params: String = "PARAM account\n") throws {
      folder = FileManager.default.temporaryDirectory
        .appending(path: "wrappa-module-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(
        at: folder.appending(path: "bin"), withIntermediateDirectories: true)
      try
        (params + """
          REGISTER TOOL echo bin/tools
          REGISTER TOOL count bin/tools
          REGISTER TOOL fail bin/tools
          REGISTER TOOL sweep bin/tools

          """).write(
          to: folder.appending(path: "module.wap"), atomically: true, encoding: .utf8)
      try "notes".write(
        to: folder.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
      let script = folder.appending(path: "bin/tools")
      try #"""
      #!/bin/sh
      here=$(cd "$(dirname "$0")/.." && pwd)
      read -r hello <&3
      printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
      none='{"type":"object","properties":{},"additionalProperties":false}'
      noArguments='{"type":"array","maxItems":0}'
      while IFS= read -r line <&3; do
        rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
        case "$line" in
          *'"signature"'*)
            case "$line" in
              *'"echo"'*) signature='{"options":{"type":"object","properties":{"shout":{"type":"boolean","default":false}},"additionalProperties":false},"arguments":{"type":"array","prefixItems":[{"type":"string","format":"wrappa:host-relative-path"}],"minItems":1,"maxItems":1},"returns":{"type":"string"}}' ;;
              *'"count"'*) signature="{\"options\":$none,\"arguments\":$noArguments,\"returns\":{\"type\":\"object\"}}" ;;
              *) signature="{\"options\":$none,\"arguments\":$noArguments,\"returns\":{\"type\":\"string\"}}" ;;
            esac
            printf '{"type":"response","id":"%s","signature":%s}\n' "$id" "$signature" >&3 ;;
          *'"run"'*)
            printf '%s\n' "$line" > "$here/run.json"
            case "$line" in
              *'"echo"'*) printf '{"type":"response","id":"%s","value":"hello"}\n' "$id" >&3 ;;
              *'"count"'*) printf '{"type":"response","id":"%s","value":{"apps":2}}\n' "$id" >&3 ;;
              *'"fail"'*) printf '{"type":"response","id":"%s","error":"no such app"}\n' "$id" >&3 ;;
              *) printf '{"type":"response","id":"%s","value":3}\n' "$id" >&3 ;;
            esac ;;
          *) printf '{"type":"response","id":"%s","error":"not this"}\n' "$id" >&3 ;;
        esac
      done

      """#.write(to: script, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    }

    /// `wrappa module ./module.wap --allow-path . <arguments>`, in the module's
    /// folder.
    func run(_ arguments: String...) async throws -> Ran {
      try await runWrappa(
        ["module", "./module.wap", "--allow-path", "."] + arguments, in: folder)
    }

    /// The `run` request the tool was last sent, if any.
    var runRequest: String? {
      try? String(contentsOf: folder.appending(path: "run.json"), encoding: .utf8)
    }

    func remove() { removeFolder(folder) }
  }

  /// @see docs/cli/module.md § "wrappa module" - wrappa module <module> lists the module's tools; listing needs no params
  @Test func withNoToolItListsTheModulesTools() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await module.run()
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output == "echo\ncount\nfail\nsweep\n")
  }

  /// @see docs/cli/module.md § "wrappa module" - --help prints them; a tool's --help needs no params
  @Test func aToolsHelpPrintsItsSignature() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await module.run("echo", "--help")
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.contains("--shout"), "\(ran.output)")
    #expect(module.runRequest == nil)
  }

  /// @see docs/cli/module.md § "wrappa module" - it prints the value the tool returns: as text, a string as it is
  /// @see docs/cli/module.md § "wrappa module" - the module's params come before the tool's name; one of a path's format is made absolute from the current directory
  @Test func aToolsTextIsPrintedAsItIs() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await module.run("--account=alice", "echo", "--shout", "notes.txt")
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output == "hello\n")
    let request = try #require(module.runRequest)
    let json = try #require(
      try JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any])
    #expect((json["params"] as? [String: String]) == ["account": "alice"])
    let arguments = try #require(json["arguments"] as? [String])
    #expect(arguments.count == 1)
    #expect(arguments.first?.hasPrefix("/") == true)
    #expect(arguments.first?.hasSuffix("/notes.txt") == true)
    #expect((json["options"] as? [[String: Any]])?.first?["name"] as? String == "shout")
  }

  /// @see docs/cli/module.md § "wrappa module" - as text, any other value as JSON indented by two spaces; or as JSON with --format json
  @Test(arguments: [["count"], ["count", "--format", "json"]])
  func anotherValueIsPrintedAsJSON(arguments: [String]) async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await runWrappa(
      ["module", "./module.wap", "--allow-path", ".", "--account=alice"] + arguments,
      in: module.folder)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let value = try JSONSerialization.jsonObject(with: Data(ran.output.utf8))
    #expect((value as? [String: Int]) == ["apps": 2])
    if !arguments.contains("json") {
      #expect(ran.output.split(separator: "\n").dropFirst().first?.hasPrefix("  \"") == true)
    }
  }

  /// @see docs/cli/module.md § "wrappa module" - refused with exit code 2 if they don't match, before the tool runs
  /// @see docs/cli/module.md § "wrappa module" - running a tool needs every param without a default
  @Test(arguments: [
    ["--account=alice", "echo", "--whisper", "notes.txt"],
    ["--account=alice", "echo"],
    ["--account=alice", "echo", "--shout=maybe", "notes.txt"],
    ["echo", "notes.txt"],
    ["--account=alice", "--colour=red", "echo", "notes.txt"],
    ["--account=alice", "frobnicate"],
  ])
  func whatTheSignatureDoesntTakeExits2(arguments: [String]) async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await runWrappa(
      ["module", "./module.wap", "--allow-path", "."] + arguments, in: module.folder)
    #expect(ran.status == 2, "\(ran.errorOutput)")
    #expect(ran.errorOutput.hasPrefix("error: "))
    #expect(module.runRequest == nil)
  }

  /// @see docs/cli/module.md § "wrappa module" - a tool that fails exits 1, printing its error
  @Test func aToolThatFailsExits1() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await module.run("--account=alice", "fail")
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("no such app"), "\(ran.errorOutput)")
  }

  /// @see docs/extensions/protocol/actions.md § "Tools" - its value is checked against returns, and one that doesn't match is an error naming the tool
  @Test func aValueThatDoesntMatchReturnsExits1() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await module.run("--account=alice", "sweep")
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("sweep"), "\(ran.errorOutput)")
  }

  /// @see docs/cli/module.md § "wrappa module" - nor a module a param of their names
  @Test func aModuleWithAParamNamedFormatFails() async throws {
    let module = try Module(params: "PARAM format --default=x\n")
    defer { module.remove() }
    let ran = try await module.run()
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("format"), "\(ran.errorOutput)")
  }

  /// @see docs/extensions/extension-points.md § "REGISTER TOOL" - <name> is registered as an instruction's is
  @Test(arguments: [["ECHO", "notes.txt"], ["Echo", "--help"]])
  func aToolIsFoundByItsNameInAnyCase(arguments: [String]) async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await runWrappa(
      ["module", "./module.wap", "--allow-path", ".", "--account=alice"] + arguments,
      in: module.folder)
    #expect(ran.status == 0, "\(ran.errorOutput)")
  }

  /// @see docs/wrapp/types.md § "Booleans given bare"
  @Test func aBoolParamGivenBareIsTrue() async throws {
    let module = try Module(params: "PARAM account\nPARAM verbose --kind=bool\n")
    defer { module.remove() }
    let ran = try await module.run("--account=alice", "--verbose", "echo", "notes.txt")
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let request = try #require(module.runRequest)
    let json = try #require(
      try JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any])
    #expect((json["params"] as? [String: Any])?["verbose"] as? Bool == true)
  }

  /// A param of another kind needs its value.
  @Test func aTextParamGivenBareExits2() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await module.run("--account", "echo", "notes.txt")
    #expect(ran.status == 2, "\(ran.errorOutput)")
    #expect(ran.errorOutput.contains("PARAM account"), "\(ran.errorOutput)")
    #expect(module.runRequest == nil)
  }

  /// @see docs/modules/overview.md § "Core modules"
  /// @see docs/cli/module.md § "wrappa module" - a bare name that isn't a core module this wrappa has fails as USE fails, unknown-module
  @Test func aCoreModuleThisWrappaDoesntHaveFails() async throws {
    let ran = try await runWrappa(["module", "steam", "audit", "--format", "json"], in: nil)
    #expect(ran.status == 1)
    #expect(
      ran.errorOutput.contains("there's no core module steam"), "\(ran.errorOutput)")
  }

  /// The CLI ships every core module: a `.wap` file using rosetta lints clean.
  /// @see docs/swift-api.md § "Configuring" - the wrappa CLI gives them all
  @Test func theCLIShipsRosetta() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-cli-rosetta-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try """
    USE rosetta
    APP --default-id=com.example.cli-rosetta
    ROSETTA::REQUIRE
    LAUNCH
      ROSETTA::REQUIRE
      RUN /usr/bin/true
    END

    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let ran = try await runWrappa(["lint", "app.wap"], in: folder)
    #expect(ran.status == 0, "\(ran.output)\(ran.errorOutput)")
  }

  /// A core module this wrappa has is named bare: a debug CLI under test has testcore.
  /// @see docs/cli/module.md § "wrappa module" - a core module by its name
  @Test func aCoreModulesToolsAreListedAndRunByItsName() async throws {
    let listed = try await runWrappa(["module", "testcore"], in: nil)
    #expect(listed.status == 0, "\(listed.errorOutput)")
    #expect(listed.output.contains("echo"), "\(listed.output)")
    let ran = try await runWrappa(["module", "testcore", "echo", "--shout", "hello"], in: nil)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.contains("HELLO"), "\(ran.output)")
  }

  /// @see docs/cli/module.md § "wrappa module" - as text, any other value as JSON indented by two spaces; or as JSON with --format json
  @Test func aCoreModulesToolPrintsJSONWithFormatJSON() async throws {
    let ran = try await runWrappa(
      ["module", "testcore", "echo", "--shout", "hello", "--format", "json"], in: nil)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let value = try JSONSerialization.jsonObject(
      with: Data(ran.output.utf8), options: .fragmentsAllowed)
    #expect(value as? String == "HELLO", "\(ran.output)")
  }

  /// @see docs/cli/module.md § "wrappa module" - a tool that fails exits 1, printing its error
  @Test func aCoreModulesToolThatFailsExits1() async throws {
    let ran = try await runWrappa(["module", "testcore", "fail"], in: nil)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("as it always does"), "\(ran.errorOutput)")
  }

  /// @see docs/cli/module.md § "wrappa module" - refused with exit code 2 if they don't match, before the tool runs
  @Test func aCoreModulesToolGivenWhatItDoesntTakeExits2() async throws {
    let ran = try await runWrappa(["module", "testcore", "echo", "--whisper", "hello"], in: nil)
    #expect(ran.status == 2, "\(ran.errorOutput)")
    #expect(ran.errorOutput.hasPrefix("error: "), "\(ran.errorOutput)")
  }

  /// Linting and planning a `.wap` file whose handlers are all core modules' starts no
  /// program: under a profile that lets the CLI start no process, both succeed, while a
  /// program's handler can't be asked under it.
  /// @see docs/swift-api.md § "Requirements" - inspect, lint, plan and format work for a `.wap` file whose handlers are all core modules'
  @Test(arguments: ["lint", "plan"])
  func aCoreOnlyWapFileIsCheckedWithoutRunningAProgram(command: String) async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-core-sandboxed-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    try """
    USE testcore
    APP --default-id=com.example.core-sandboxed
    TESTCORE::STAMP Resources/a.txt
    EDIT --shout Resources/a.txt
    LAUNCH
      TESTCORE::STAMP Resources/b.txt
    END

    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    // A program's handler, which only a process can answer.
    try """
    APP --default-id=com.example.program-sandboxed
    REGISTER INSTRUCTION hi ./hi.sh
    HI

    """.write(to: folder.appending(path: "Programs"), atomically: true, encoding: .utf8)
    let script = folder.appending(path: "hi.sh")
    try "#!/bin/sh\nexit 1\n".write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    // Not denying process-exec, which macOS also checks for a file's being executable
    // (access(2)'s X_OK), so a program on the PATH would look missing.
    let profile = "(version 1)\n(allow default)\n(deny process-fork)\n"

    let ran = try await runWrappa([command, "app.wap"], in: folder, sandbox: profile)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let program = try await runWrappa(
      ["lint", "Programs", "--allow-path", "."], in: folder, sandbox: profile)
    #expect(program.status == 1)
    #expect(program.errorOutput.contains("isn't sandboxed"), "\(program.errorOutput)")
  }

  /// docs/swift-api.md § "Requirements" - a build in a sandbox fails before its first step.
  @Test func aBuildInASandboxFailsSayingSo() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-sandboxed-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    try Data("APP --default-id=com.example.app\nLAUNCH /usr/bin/true\n".utf8)
      .write(to: folder.appending(path: "app.wap"))
    let ran = try await runWrappa(
      ["build", "app.wap", "--out", "Out.app", "--reporter", "json"], in: folder,
      sandbox: "(version 1) (allow default)")
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("\"code\":\"caller-is-sandboxed\""), "\(ran.errorOutput)")
  }

  /// @see docs/modules/overview.md § "Importing" - a file starts with ./, ../ or /
  @Test func aModulesFileWithoutDotSlashIsShownHowItsWritten() async throws {
    let module = try Module()
    defer { module.remove() }
    let ran = try await runWrappa(
      ["module", "module.wap", "--allow-path", "."], in: module.folder)
    #expect(ran.status == 1)
    #expect(
      ran.errorOutput.contains("a module's file is written ./module.wap"),
      "\(ran.errorOutput)")
  }
}
