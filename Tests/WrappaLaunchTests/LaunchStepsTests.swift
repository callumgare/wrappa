import Foundation
import Testing
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaTestSupport
import WrappaValues

@testable import WrappaLaunch

/// A block's `launch.json`, written by hand: its steps, and the states it starts from.
func blockLaunch(_ steps: [String], states: String = "{}") -> String {
  """
  {"format": "wrappa-plan/1", "launch": {"statements": [\(steps.joined(separator: ",\n"))],
   "states": \(states), "signals": []}, "stores": [], "app": {}}
  """
}

/// A planned `RUN` at `line`, its command's parts as JSON.
func runNode(_ parts: String, line: Int) -> String {
  """
  {"keyword": "RUN", "options": [], "arguments": [{"command": [\(parts)]}], "as": null,
   "body": null, "at": {"file": "app.wap", "line": \(line), "column": 3, "via": []},
   "programs": []}
  """
}

/// A `${…}` read into a command, known when reached.
func readPart(_ name: String, quoted: String = "none") -> String {
  #"{"read": {"expression": {"read": "\#(name)"}}, "quoted": "\#(quoted)"}"#
}

/// @see docs/wrapp/instructions/launch.md § "The block form"
@Suite struct LaunchStepsTests {
  /// @see docs/wrapp/value-expressions.md § "The failure a `TRY` reads"
  @Test(.timeLimit(.minutes(1)))
  func aTryInAnElseReadsItsOwnFailure() async throws {
    let app = try SessionApp(launchJSON: nil)
    defer { app.remove() }
    let out = app.folder.appending(path: "out").path(percentEncoded: false)
    let inner = """
      {"keyword": "TRY", "options": [], "arguments": [], "as": null,
       "at": {"file": "app.wap", "line": 7, "column": 5, "via": []}, "branches": [
        {"condition": null, "body": [\(runNode(#""exit 5""#, line: 8))]},
        {"condition": null, "body": [\(runNode(#""echo inner ", \#(readPart("error.exit-code")), " >> \#(out)""#, line: 10))]}
      ]}
      """
    let outer = """
      {"keyword": "TRY", "options": [], "arguments": [], "as": null,
       "at": {"file": "app.wap", "line": 4, "column": 3, "via": []}, "branches": [
        {"condition": null, "body": [\(runNode(#""exit 4""#, line: 5))]},
        {"condition": null, "body": [\(inner),
          \(runNode(#""echo outer ", \#(readPart("error.exit-code")), " >> \#(out)""#, line: 12))]}
      ]}
      """
    try Data(blockLaunch([outer]).utf8).write(
      to: app.contents.appending(path: "Resources/wrappa/launch.json"))
    let outcome = await app.run()
    #expect(outcome.exitStatus == 0)
    #expect(try String(contentsOfFile: out, encoding: .utf8) == "inner 5\nouter 4\n")
  }

  /// @see docs/wrapp/syntax.md § "A raw command" - a list, empty or not, with anything
  /// else in its word is an error
  @Test(.timeLimit(.minutes(1)))
  func aListGluedToAWordFailsTheStepWhenReached() async throws {
    let app = try SessionApp(
      launchJSON: blockLaunch(
        [runNode(#""echo x", \#(readPart("state.flags"))"#, line: 4)],
        states: #"{"flags": ["a", "b"]}"#))
    defer { app.remove() }
    let outcome = await app.run()
    #expect(outcome.exitStatus == 1)
    #expect(outcome.failure?.message.contains("a list is one word") == true)
    #expect(outcome.failure?.message.contains("RUN at app.wap:4") == true)
  }

  /// @see docs/app-runtime.md § "Quitting" - in a block, no later step runs
  @Test(.timeLimit(.minutes(1)))
  func aLoopThatStartsNothingCanStillBeQuit() async throws {
    let set = """
      {"keyword": "SET", "options": [], "arguments": [{"value": "n"}], "as": null, "body": null,
       "value": {"expression": {"op": "+", "args": [{"read": "state.n"}, {"value": 1}]}},
       "at": {"file": "app.wap", "line": 5, "column": 5, "via": []}}
      """
    let loop = """
      {"keyword": "WHILE", "options": [], "arguments": [], "as": null,
       "condition": {"value": true}, "body": [\(set)],
       "at": {"file": "app.wap", "line": 4, "column": 3, "via": []}}
      """
    let app = try SessionApp(launchJSON: blockLaunch([loop], states: #"{"n": 0}"#))
    defer { app.remove() }
    let session = LaunchSession(app.settings, ui: app.ui)
    let running = Task { await session.run() }
    // Once the loop has gone round, however long a loaded Mac takes to get there.
    try await waitUntil("the loop went round") { await session.states["n"] != .number(0) }
    await session.quit(signal: SIGTERM)
    let outcome = await running.value
    #expect(outcome == LaunchOutcome(exitStatus: 0, wasQuit: true))
  }
}

/// What a launch's values read, by name.
@Suite struct LaunchScopeTests {
  @Test func aReadIsKeptUnderItsNameWithItsModules() {
    #expect(LaunchScope.split(read: "state.mode")! == ("state", "mode"))
    #expect(LaunchScope.split(read: "engine::state.mode")! == ("state", "engine::mode"))
    #expect(LaunchScope.split(read: "a::b::const.x")! == ("const", "a::b::x"))
    #expect(LaunchScope.split(read: "nothing") == nil)
  }

  /// @see docs/wrapp/value-expressions.md § "The failure a `TRY` reads"
  @Test func theFailureIsReadByItsFields() {
    var scope = LaunchScope(states: ["mode": "a"])
    #expect(scope.resolve("error.step") == nil)
    scope.failures.append(
      LaunchFailure("it failed", step: PlanLocation(file: "app.wap", line: 12, column: 3)))
    #expect(scope.resolve("error.step") == "app.wap:12")
    #expect(scope.resolve("error.exit-code") == .null)
    #expect(scope.resolve("error.message") == "it failed")
    #expect(scope.resolve("state.mode") == "a")
  }
}

/// docs/app-runtime.md § "Before the first step" - the programs a launch uses are looked
/// for on the Mac that opens the app.
@Suite struct LaunchProgramsTests {
  @Test func aBareNameIsLookedForOnTheLaunchersPATH() throws {
    let finder = LaunchPrograms(
      contents: URL(fileURLWithPath: "/nonexistent"), environment: ["PATH": "/nowhere:/bin"])
    try finder.check(WrittenProgram("sh"))
    #expect(throws: LaunchFailure.self) {
      try finder.check(WrittenProgram("wrappa-no-such-program"))
    }
  }

  /// @see docs/app-runtime.md § "Before the first step" - a script's interpreter, read
  /// from the script's first line as the app is opened
  @Test func aScriptInTheAppHasItsInterpreterLookedFor() throws {
    let folder = try testFolder("programs")
    defer { try? FileManager.default.removeItem(at: folder) }
    let tools = folder.appending(path: "MacOS", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
    let scripts = [
      "fine": "#!/bin/sh\n", "missing": "#!/nonexistent/interpreter\n",
      "env-missing": "#!/usr/bin/env wrappa-no-such-interpreter\n",
      "env-fine": "#!/usr/bin/env sh\n",
    ]
    for (name, text) in scripts {
      let file = tools.appending(path: name)
      try Data(text.utf8).write(to: file)
      chmod(file.path(percentEncoded: false), 0o755)
    }
    let finder = LaunchPrograms(contents: folder, environment: ["PATH": "/usr/bin:/bin"])
    try finder.check(WrittenProgram("MacOS/fine"))
    try finder.check(WrittenProgram("./MacOS/env-fine"))
    for name in ["MacOS/missing", "MacOS/env-missing"] {
      do {
        try finder.check(WrittenProgram(name))
        Issue.record("\(name)'s interpreter was found")
      } catch {
        #expect(error.message.contains("interpreter"))
      }
    }
    #expect(throws: LaunchFailure.self) { try finder.check(WrittenProgram("MacOS/none")) }
  }

  /// With no `PATH`, the step's `/bin/sh` looks on its own default folders.
  @Test func withNoPATHABareNameIsLookedForAsTheShellDoes() async throws {
    let shell = try await runProgram(
      "/usr/bin/env", ["-i", "/bin/sh", "-c", "printf %s \"$PATH\""])
    #expect(shell.output == LaunchPrograms.shellDefaultPath)
    let finder = LaunchPrograms(contents: URL(fileURLWithPath: "/nonexistent"), environment: [:])
    try finder.check(WrittenProgram("sh"))
  }

  /// An empty or relative folder of the `PATH` is read from the working folder,
  /// `Contents/`, as the shell reads it.
  @Test func anEmptyOrRelativeFolderOfThePATHIsReadFromContents() throws {
    let folder = try testFolder("programs-relative")
    defer { try? FileManager.default.removeItem(at: folder) }
    try script("#!/bin/sh\n", at: folder.appending(path: "MacOS/tool"))
    try script("#!/bin/sh\n", at: folder.appending(path: "top"))
    for path in ["/nowhere:MacOS", "/nowhere:./MacOS"] {
      try LaunchPrograms(contents: folder, environment: ["PATH": path])
        .check(WrittenProgram("tool"))
    }
    for path in ["", "/nowhere:", ":/nowhere"] {
      try LaunchPrograms(contents: folder, environment: ["PATH": path])
        .check(WrittenProgram("top"))
    }
    #expect(throws: LaunchFailure.self) {
      try LaunchPrograms(contents: folder, environment: ["PATH": "/nowhere"])
        .check(WrittenProgram("top"))
    }
  }

  /// `env`'s options and assignments change where it looks for a script's interpreter:
  /// `-P`'s folders, a path as it is, a `PATH=…` of its own, none with `-i`.
  @Test func envsOptionsDecideWhereTheInterpreterIsLookedFor() throws {
    let folder = try testFolder("programs-env")
    defer { try? FileManager.default.removeItem(at: folder) }
    let interpreter = folder.appending(path: "bin/wrappa-fixture-interpreter")
    try script("#!/bin/sh\n", at: interpreter)
    let bin = folder.appending(path: "bin").path(percentEncoded: false)
    let lines = [
      ("-P \(bin) wrappa-fixture-interpreter", true),
      ("-P bin wrappa-fixture-interpreter", true),
      ("\(interpreter.path(percentEncoded: false))", true),
      ("PATH=\(bin) wrappa-fixture-interpreter", true),
      ("bin/wrappa-fixture-interpreter", true),
      ("wrappa-fixture-interpreter", false),
      ("-P /nowhere sh", false),
      ("-i sh", true),
      ("-i wrappa-fixture-interpreter", false),
      ("/nowhere/wrappa-fixture-interpreter", false),
    ]
    let finder = LaunchPrograms(contents: folder, environment: ["PATH": "/usr/bin:/bin"])
    for (index, (line, found)) in lines.enumerated() {
      try script("#!/usr/bin/env \(line)\n", at: folder.appending(path: "MacOS/s\(index)"))
      do {
        try finder.check(WrittenProgram("MacOS/s\(index)"))
        #expect(found, "#!/usr/bin/env \(line) was found")
      } catch {
        #expect(!found, "#!/usr/bin/env \(line): \(error.message)")
      }
    }
    // With `-i`, `env` looks on `/usr/bin:/bin`, whatever the launcher's `PATH`.
    try script("#!/usr/bin/env -i wrappa-fixture-interpreter\n", at: folder.appending(path: "i"))
    #expect(throws: LaunchFailure.self) {
      try LaunchPrograms(contents: folder, environment: ["PATH": bin]).check(WrittenProgram("i"))
    }
  }

  private func script(_ text: String, at file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
    chmod(file.path(percentEncoded: false), 0o755)
  }
}
