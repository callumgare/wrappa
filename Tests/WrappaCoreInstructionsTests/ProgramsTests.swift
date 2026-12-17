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
    // In double quotes, a backslash is kept but before `$`, a backquote, `"`, `\`.
    ("\"a\\b\" x", "a\\b"), ("\"a\\\"b\" x", "a\"b"),
    // Quoted, a reserved word is an ordinary word: the shell runs a program of its name.
    ("\"if\" x", "if"), ("'time' make", "time"),
  ])
  func aPathOrABareNameIsAProgram(command: String, program: String) {
    #expect(ShellWords.firstProgram(command) == program)
  }

  @Test(arguments: [
    "export GAME_DIR=Resources/game && ./install.sh", "GAME_DIR=x ./install.sh", "set -e; x",
    "if true; then x; fi", "for f in a; do x; done", "( x )", "(sleep 1; x) &", "{ x; }",
    "! x", "exec x", "cd Resources && node build.js", "$CC -o x", "`which cc` x", "2>/dev/null x",
    "> out x", "", "   ", "# a comment", "FOO+=1 x",
    // A built-in quoted is still the built-in; bash's own, which macOS has no program of.
    "'exec' x", "\"exit\" 3", "'export' A=1", "e\\xec x", "declare -x A=1", "pushd x",
    "typeset A", "shopt -s x", "builtin echo x", "let a=1", "time make", "[[ -e x ]]",
  ])
  func anAssignmentBuiltInKeywordOrComputedWordIsNone(command: String) {
    #expect(ShellWords.firstProgram(command) == nil)
  }
}

/// The name `env` looks up in a shebang, past its options and their arguments.
/// @see docs/isolation.md § "How one is resolved"
@Suite struct EnvShebangTests {
  @Test(arguments: [
    "fakepy", "-S fakepy -u", "-Sfakepy -u", "-i fakepy", "-u NAME fakepy", "-uNAME fakepy",
    "-iu NAME fakepy", "-C /tmp fakepy", "-P /bin fakepy", "-- fakepy", "A=1 fakepy",
    "-S -u NAME A=1 fakepy x",
  ])
  func optionsAndTheirArgumentsAreSkipped(argument: String) {
    #expect(Shebang(interpreter: "/usr/bin/env", argument: argument).envName == "fakepy")
  }

  /// `-P`, `-i`, `-u PATH` and `PATH=…` change where `env` looks.
  @Test func whereEnvLooksIsRead() {
    func call(_ argument: String) -> EnvCall? {
      Shebang(interpreter: "/usr/bin/env", argument: argument).envCall
    }
    #expect(call("fakepy") == EnvCall(name: "fakepy"))
    #expect(call("-P /opt/bin fakepy") == EnvCall(name: "fakepy", alternativePath: "/opt/bin"))
    #expect(call("-P/opt/bin fakepy") == EnvCall(name: "fakepy", alternativePath: "/opt/bin"))
    #expect(call("-i fakepy") == EnvCall(name: "fakepy", path: .unset))
    #expect(call("-u PATH fakepy") == EnvCall(name: "fakepy", path: .unset))
    #expect(call("-u HOME fakepy") == EnvCall(name: "fakepy"))
    #expect(call("PATH=/x:y fakepy") == EnvCall(name: "fakepy", path: .given("/x:y")))
    #expect(call("/opt/bin/fakepy") == EnvCall(name: "/opt/bin/fakepy"))
  }
}

/// A file that only looks like a Mach-O is read as none, never trapping.
@Suite struct MachOTests {
  @Test func aUniversalBinaryCutShortHasNoSlices() throws {
    let file = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-macho-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    // Two entries promised, a byte of one there.
    try Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2, 0, 0, 0, 1, 0]).write(to: file)
    #expect(MachO.slices(of: file).isEmpty)
  }

  @Test func aSliceOffsetPastAnyFileHasNoSlice() throws {
    let file = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-macho-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    // A 64-bit table whose one entry's offset is the largest there is.
    var bytes: [UInt8] = [0xca, 0xfe, 0xba, 0xbf, 0, 0, 0, 1]
    bytes += [0, 0, 0, 0, 0, 0, 0, 0] + [UInt8](repeating: 0xff, count: 8)
    bytes += [UInt8](repeating: 0, count: 16)
    try Data(bytes).write(to: file)
    #expect(MachO.slices(of: file).isEmpty)
  }
}

/// docs/wrapp/types.md § "Text with a meaning" - `duration`, Go's format.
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
    // The interpreter's folder is on the step's PATH too, for env to find it, in the
    // search path's order.
    #expect(
      resolver.stepSearchPath(programs: [program])
        == ["/\(rootPath)/tools", "/\(rootPath)/py/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"])
  }

  /// docs/isolation.md § "The search path" - a program's folder keeps its place, so the
  /// shell finds the program planning resolved, not macOS's of the same name.
  @Test func theStepsPathFindsTheProgramPlanningResolved() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try script("brew/bin/true", "#!/bin/sh\n")
    _ = try script("other/bin/x", "#!/bin/sh\n")
    let resolver = ProgramResolver(
      searchPath: ["/\(rootPath)/other/bin", "/\(rootPath)/brew/bin", "/usr/bin", "/bin"],
      access: Access())
    let program = try #require(try resolver.resolve("true"))
    #expect(program.path == "/\(rootPath)/brew/bin/true")
    #expect(
      resolver.stepSearchPath(programs: [program])
        == ["/\(rootPath)/brew/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"])
  }

  /// docs/isolation.md § "How one is resolved" - a link elsewhere to one of macOS's own
  /// programs is allowed, and its folder put on the step's PATH.
  @Test func aLinkElsewhereToMacOSsOwnIsAllowed() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: root.appending(path: "bin"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: "/\(rootPath)/bin/shell", withDestinationPath: "/bin/zsh")
    let resolver = ProgramResolver(searchPath: ["/\(rootPath)/bin", "/usr/bin"], access: Access())
    let program = try #require(try resolver.resolve("shell"))
    #expect(program.path == "/bin/zsh")
    #expect(program.allowed.exact == ["/\(rootPath)/bin/shell"])
    #expect(resolver.stepSearchPath(programs: [program]).first == "/\(rootPath)/bin")
  }

  /// docs/isolation.md § "How one is resolved" - the links met on the way to a file, each
  /// allowed exactly, links within links included.
  @Test func theLinksMetAreFound() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try script("Cellar/pcre/1/lib/libp.dylib", "")
    try FileManager.default.createDirectory(
      at: root.appending(path: "opt"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: "/\(rootPath)/opt/pcre", withDestinationPath: "../Cellar/pcre/1")
    try FileManager.default.createSymbolicLink(
      atPath: "/\(rootPath)/opt/alias", withDestinationPath: "pcre")
    #expect(
      ProgramResolver.linksMet("/\(rootPath)/opt/pcre/lib/libp.dylib") == ["/\(rootPath)/opt/pcre"])
    #expect(
      ProgramResolver.linksMet("/\(rootPath)/opt/alias/lib/libp.dylib")
        == ["/\(rootPath)/opt/alias", "/\(rootPath)/opt/pcre"])
    #expect(ProgramResolver.linksMet("/\(rootPath)/Cellar/pcre/1/lib/libp.dylib").isEmpty)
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
      searchPath: ["/usr/bin", "/bin"], access: Access(),
      developerFolder: "/\(rootPath)/Developer")
    let git = try #require(try tools.resolve("git"))
    #expect(git.path == "/\(rootPath)/Developer/usr/bin/git")
    #expect(git.installation == "/\(rootPath)/Developer")
    // The developer folder's program is found before the stub, which can't run in a step's
    // sandbox.
    #expect(
      tools.stepSearchPath(programs: [git])
        == ["/\(rootPath)/Developer/usr/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    // Named by its path, it would be the stub that runs.
    #expect {
      try tools.resolve("/usr/bin/git")
    } throws: { error in
      (error as? ProgramNotFound)?.check == "developer-tool-by-path"
    }
    let none = ProgramResolver(searchPath: ["/usr/bin"], access: Access(), developerFolder: nil)
    #expect {
      try none.resolve("git")
    } throws: { error in
      (error as? ProgramNotFound)?.check == "needs-command-line-tools"
    }
  }

  /// docs/isolation.md § "How one is resolved" - the libraries it loads, read from its load
  /// commands, `@rpath` and `@loader_path` followed.
  @Test func librariesAreFoundThroughRpath() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let made = try await runProgram(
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

  /// docs/isolation.md § "How one is resolved" - a library loaded through a link (Homebrew's
  /// `opt/`) has the link allowed; `@rpath` is looked up in the rpaths of what loaded it,
  /// up to the executable's, as dyld does.
  @Test func librariesThroughLinksAndTheirLoadersRpaths() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    do {
      try await LinkedLibraries.make(in: root)
    } catch {
      try Test.cancel("can't compile here: \(error)")
    }
    let resolver = ProgramResolver(searchPath: [], access: Access())
    let program = try #require(try resolver.resolve("/\(rootPath)/bin/tool"))
    #expect(
      Set(program.libraries.map(\.path))
        == ["/\(rootPath)/Cellar/a/1/lib/liba.dylib", "/\(rootPath)/Cellar/b/1/lib/libb.dylib"])
    #expect(program.allowed.exact == ["/\(rootPath)/opt/a"])
  }
}
