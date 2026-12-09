import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaCoreInstructions

/// The program a command starts: its first word, when it names one.
/// @see docs/isolation.md § "Which programs"
@Suite struct FirstWordTests {
  @Test(arguments: [
    ("node build.js", "node"),
    ("  ./install.sh --quiet", "./install.sh"),
    ("MacOS/helper sleep 3s", "MacOS/helper"),
    ("'/opt/my tools/x' a", "/opt/my tools/x"),
    ("tool-a && tool-b", "tool-a"),
    ("tool;other", "tool"),
  ])
  func aPathOrABareNameIsAProgram(command: String, program: String) {
    #expect(ShellWords.firstProgram(command) == program)
  }

  @Test(arguments: [
    "export GAME_DIR=Resources/game && ./install.sh", "GAME_DIR=x ./install.sh", "set -e; x",
    "if true; then x; fi", "for f in a; do x; done", "( x )", "(sleep 1; x) &", "{ x; }",
    "! x", "exec x", "cd Resources && node build.js", "$CC -o x", "`which cc` x", "2>/dev/null x",
    "> out x", "", "   ",
  ])
  func anAssignmentBuiltInKeywordOrComputedWordIsNone(command: String) {
    #expect(ShellWords.firstProgram(command) == nil)
  }
}

/// docs/wrappfile/types.md § "Text with a meaning" - `duration`, Go's format.
@Suite struct DurationTests {
  @Test(arguments: [
    ("30s", 30.0), ("1h30m", 5400), ("1.5h", 5400), ("500ms", 0.5), ("2m3s", 123), (".5s", 0.5),
  ])
  func readsDockersFormat(text: String, seconds: Double) {
    #expect(DurationText.seconds(text) == seconds)
  }

  @Test(arguments: ["", "30", "s", "1x", "1..2s", "-1s", "1 s"])
  func refusesAnythingElse(text: String) {
    #expect(DurationText.seconds(text) == nil)
  }
}

/// Resolving a program: links, installations, shebangs, xcrun stubs and libraries.
/// @see docs/isolation.md § "How one is resolved"
@Suite struct ProgramResolverTests {
  let root: URL

  init() throws {
    root = Access.realPath(
      FileManager.default.temporaryDirectory
        .appending(path: "wrappa-programs-\(UUID().uuidString)", directoryHint: .isDirectory))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  func script(_ path: String, _ text: String) throws -> URL {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    return file
  }

  var rootPath: String { root.path(percentEncoded: false).trimmingCharacters(in: ["/"]) }

  @Test func macOSsOwnProgramsNeedNothing() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let resolver = ProgramResolver(searchPath: ["/usr/bin", "/bin"], access: Access())
    #expect(try resolver.resolve("ls") == nil)
    #expect(try resolver.resolve("/usr/bin/true") == nil)
  }

  @Test func oneNotFoundIsAnError() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let resolver = ProgramResolver(searchPath: ["/usr/bin"], access: Access())
    #expect(throws: ProgramNotFound.self) { try resolver.resolve("wrappa-no-such-tool") }
    #expect(throws: ProgramNotFound.self) { try resolver.resolve("/nowhere/tool") }
  }

  /// docs/isolation.md § "How one is resolved" - Homebrew, MacPorts and Nix, and the folder
  /// above a `bin/` an allowed path covers.
  @Test func installationsAreRecognised() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let resolver = ProgramResolver(
      searchPath: [], access: Access(paths: ["/\(rootPath)/allowed"]))
    #expect(
      resolver.installation(of: "/opt/homebrew/Cellar/node/23.1.0/bin/node")
        == "/opt/homebrew/Cellar/node/23.1.0")
    #expect(
      resolver.installation(of: "/usr/local/Cellar/openssl@3/3.4.0/lib/libssl.3.dylib")
        == "/usr/local/Cellar/openssl@3/3.4.0")
    #expect(resolver.installation(of: "/opt/local/bin/port") == "/opt/local")
    #expect(
      resolver.installation(of: "/nix/store/abc123-python-3.12/bin/python3")
        == "/nix/store/abc123-python-3.12")
    #expect(
      resolver.installation(of: "/\(rootPath)/allowed/tool/bin/tool") == "/\(rootPath)/allowed/tool"
    )
    #expect(resolver.installation(of: "/\(rootPath)/other/tool/bin/tool") == nil)
    #expect(resolver.installation(of: "/Users/someone/bin/tool") == nil)
  }

  @Test func aShebangsInterpreterIsResolvedAndEnvsNameLookedUp() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try script("py/bin/fakepy", "#!/bin/sh\nexit 0\n")
    _ = try script("tools/run", "#!/usr/bin/env -S fakepy -u\nprint(1)\n")
    let resolver = ProgramResolver(
      searchPath: ["/\(rootPath)/tools", "/\(rootPath)/py/bin", "/usr/bin"], access: Access())
    let program = try #require(try resolver.resolve("run"))
    guard case .program(let interpreter) = program.interpreter else {
      Issue.record("no interpreter: \(program)")
      return
    }
    #expect(interpreter.path == "/\(rootPath)/py/bin/fakepy")
    // The interpreter's folder is on the step's PATH too, for env to find it.
    #expect(
      resolver.stepSearchPath(programs: [program])
        == ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/\(rootPath)/tools", "/\(rootPath)/py/bin"])
  }

  @Test func aProgramInTheTreeHasItsInterpreterReadWhenBuilt() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let planned = ProgramResolver(searchPath: [], access: Access())
    let atPlan = try #require(try planned.resolve("./MacOS/hi"))
    #expect(atPlan.path == "MacOS/hi")
    #expect(atPlan.interpreter == .decidedWhenBuilt)
    _ = try script("Contents/MacOS/hi", "#!/bin/sh\necho hi\n")
    let built = ProgramResolver(
      searchPath: [], access: Access(), tree: root.appending(path: "Contents"))
    let atBuild = try #require(try built.resolve("./MacOS/hi"))
    guard case .program(let interpreter) = atBuild.interpreter else {
      Issue.record("no interpreter: \(atBuild)")
      return
    }
    #expect(interpreter.path == "/bin/sh")
    #expect(throws: ProgramNotFound.self) { try planned.resolve("../../outside") }
  }

  /// docs/isolation.md § "How one is resolved" - a stub is an executable in `/usr/bin`
  /// that links `libxcselect.dylib`, handing off to the developer folder's program.
  @Test func anXcrunStubIsTheDeveloperFoldersProgram() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    guard FileManager.default.fileExists(atPath: "/usr/bin/git") else { return }
    #expect(
      MachO.links(URL(fileURLWithPath: "/usr/bin/git"), library: "/usr/lib/libxcselect.dylib"))
    #expect(!MachO.links(URL(fileURLWithPath: "/bin/ls"), library: "/usr/lib/libxcselect.dylib"))
    _ = try script("Developer/usr/bin/git", "#!/bin/sh\n")
    let tools = ProgramResolver(
      searchPath: ["/usr/bin"], access: Access(), developerFolder: "/\(rootPath)/Developer")
    #expect(try tools.resolve("git")?.path == "/\(rootPath)/Developer/usr/bin/git")
    let none = ProgramResolver(searchPath: ["/usr/bin"], access: Access(), developerFolder: nil)
    #expect {
      try none.resolve("git")
    } throws: { error in
      (error as? ProgramNotFound)?.check == "needs-command-line-tools"
    }
  }

  /// docs/isolation.md § "How one is resolved" - the libraries it loads, read from its load
  /// commands, `@rpath` and `@loader_path` followed.
  @Test func librariesAreFoundThroughRpath() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let made = try runProgram(
      "/bin/sh",
      [
        "-c",
        """
        mkdir -p lib bin && printf 'int f(void){return 1;}' > f.c && \
        printf 'int f(void); int main(void){return f();}' > m.c && \
        xcrun clang -dynamiclib -install_name @rpath/libf.dylib -o lib/libf.dylib f.c && \
        xcrun clang -o bin/tool m.c -Llib -lf -Wl,-rpath,@loader_path/../lib
        """,
      ], currentDirectory: root)
    guard made.status == 0 else {
      try Test.cancel("can't compile here: \(made.errorOutput)")
    }
    let resolver = ProgramResolver(searchPath: [], access: Access())
    let program = try #require(try resolver.resolve("/\(rootPath)/bin/tool"))
    #expect(program.libraries.map(\.path) == ["/\(rootPath)/lib/libf.dylib"])
    #expect(program.allowed.paths.contains("/\(rootPath)/lib/libf.dylib"))
  }
}
