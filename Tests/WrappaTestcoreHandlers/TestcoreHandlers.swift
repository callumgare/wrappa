// testcore's handlers: a core module only tests have, which its `.wap` file
// (Tests/CoreModules/testcore/testcore.wap) registers at ./Handlers/, served in-process
// by a debug build of wrappa and its launcher, and as the program wrappa-testcore-handler
// for the handlers/core-both-ways-* cases
// (docs/testing.md § "testcore and the modules' stand-ins"). What each type does is what Tests/Fixtures/README.md, under "Core modules",
// says, and what the core-* cases' expected files are written from. Debug builds only: a
// release build of wrappa or its launcher has no testcore.
#if DEBUG
  import Darwin
  import Foundation
  import WrappaExtensionKit

  package enum TestcoreHandlers: WrappaHandlerProgram {
    package static let revision: String? = nil
    package static let handlers: [any WrappaHandler.Type] = [
      Stamp.self, Peek.self, Fetch.self, TestcoreRunner.self, TestcoreScheme.self,
      ShoutEditor.self, Scratch.self, Ticks.self, Reaches.self, EchoTool.self, FailTool.self,
    ]
  }

  /// STAMP: writes its text to a file in the tree, triggers `STAMPED`, then runs
  /// `/bin/echo stamped <file>`; with `--call`, calls `RUN echo called <file>` after.
  struct Stamp: WrappaInstruction {
    static let keyword = "STAMP"
    static let usableIn: Set<Use> = [.build, .launch]
    static let events = [InstructionEvent("STAMPED", fields: ["file": .text])]

    @Option(name: "text") var text = "stamped"
    @Option(name: "call") var call = false
    @Argument(name: "file", kind: .text(.appRelativePath)) var file: String

    init() {}

    func body(_ step: any StepContext) async throws {
      let (file, text) = (file, text)
      try await step.fsAccess(program: "echo")
      try await step.work("stamp \(file)") {
        let target = try step.tree().appending(path: file)
        try FileManager.default.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (text + "\n").write(to: target, atomically: true, encoding: .utf8)
        try await step.trigger("STAMPED", ["file": .string(file)])
        let status = try await step.runProgram(
          "/bin/echo", arguments: ["stamped", file], environment: [:])
        if status != 0 { throw step.refuse("echo exited \(status)") }
      }
      if call { try await step.run("echo called \(file)") }
    }
  }

  /// PEEK: copies a file of the Mac's into the tree, with `cp` in the step's sandbox, or
  /// with `--directly` itself, asking its step for the file.
  struct Peek: WrappaInstruction {
    static let keyword = "PEEK"
    static let usableIn: Set<Use> = [.build]

    @Option(name: "declare") var declare = false
    @Option(name: "directly") var directly = false
    @Argument(name: "source", kind: .text(.hostRelativePath)) var source: String
    @Argument(name: "file", kind: .text(.appRelativePath)) var file: String

    init() {}

    func body(_ step: any StepContext) async throws {
      let (source, file, directly) = (source, file, directly)
      try await step.fsAccess(program: "cp")
      if declare { _ = try await step.fsAccess(source, checksum: nil) }
      try await step.work("peek \(source)") {
        if directly {
          let read = try await step.fsAccess(source, checksum: nil)
          let target = try step.tree().appending(path: file)
          try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
          try FileManager.default.copyItem(at: read, to: target)
          return
        }
        try FileManager.default.createDirectory(
          at: try step.tree().appending(path: file).deletingLastPathComponent(),
          withIntermediateDirectories: true)
        let status = try await step.runProgram(
          "/bin/cp", arguments: [source, file], environment: [:])
        if status != 0 { throw step.refuse("cp exited \(status)") }
      }
    }
  }

  /// FETCH: downloads a URL it declares, and copies what's downloaded into the tree.
  struct Fetch: WrappaInstruction {
    static let keyword = "FETCH"
    static let usableIn: Set<Use> = [.build]

    @Option(name: "checksum") var checksum = ""
    @Argument(name: "url", kind: .text(.url)) var url: String
    @Argument(name: "file", kind: .text(.appRelativePath)) var file: String

    init() {}

    func body(_ step: any StepContext) async throws {
      let (url, file) = (url, file)
      let downloaded = try await step.download(url, checksum: checksum.isEmpty ? nil : checksum)
      try await step.work("fetch \(url)") {
        let target = try step.tree().appending(path: file)
        try FileManager.default.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: downloaded, to: target)
      }
    }
  }

  /// The command runner for `tc <program> <argument>…`: runs the program, or as a
  /// process starts it, says it's ready, and waits for it.
  struct TestcoreRunner: WrappaCommandRunner {
    func resolve(_ command: JSONValue, context: RequestContext) async throws
      -> CommandResolution
    {
      guard let text = command.stringValue, text.hasPrefix("tc ") else { return .notMine }
      return .handle
    }

    func body(_ step: any StepContext, running run: CommandUse) async throws {
      let words = (run.command.stringValue ?? "").split(separator: " ").map(String.init)
      guard words.count >= 2 else { throw step.refuse("tc runs a program: tc <program> …") }
      let (program, arguments) = (words[1], Array(words.dropFirst(2)))
      let process = run.process != nil
      if process { try await step.process(ready: true, stop: ["signal": "TERM"]) }
      try await step.fsAccess(program: program)
      try await step.work("tc \(program)") {
        guard process else {
          let status = try await step.runProgram(
            program, arguments: arguments, environment: [:])
          if status != 0 { throw step.refuse("\(program) exited \(status)") }
          return
        }
        let started = try await Self.start(program, arguments: arguments, step)
        try await step.started(program, pid: started.pid)
        try await step.ready()
        _ = await started.exit()
      }
    }

    /// Starts the program without waiting for it: through wrappa in-process, or as a
    /// child of the program's own.
    private static func start(
      _ program: String, arguments: [String], _ step: any StepContext
    ) async throws -> CoreStartedProgram {
      if let core = step as? any CoreModuleStepContext {
        return try await core.startProgram(program, arguments: arguments, environment: [:])
      }
      let child = Process()
      child.executableURL = URL(fileURLWithPath: program)
      child.arguments = arguments
      child.environment = [:]
      child.currentDirectoryURL = try step.tree()
      try child.run()
      return CoreStartedProgram(pid: child.processIdentifier) {
        await withCheckedContinuation { continuation in
          // A thread of its own: waiting for the program on DispatchQueue.global() holds one
          // of its few threads for as long as the program runs.
          Thread.detachNewThread {
            child.waitUntilExit()
            continuation.resume(returning: child.terminationStatus)
          }
        }
      }
    }

    func stop(_ input: JSONValue, pid: Int32) async throws {
      kill(pid, SIGTERM)
      while kill(pid, 0) == 0 {
        try await Task.sleep(for: .milliseconds(20))
      }
    }
  }

  /// The path scheme `tc`: `tc://app/<path>` is `Resources/<path>`, and `tc://files/<name>`
  /// is its own to download, a file holding `tc <name>`.
  struct TestcoreScheme: WrappaPathScheme {
    static let name = "tc"

    func resolve(_ path: String, use: PathUse, context: RequestContext) async throws
      -> PathResolution
    {
      if use == .app, path.hasPrefix("tc://app/") {
        return .path("Resources/" + path.dropFirst("tc://app/".count))
      }
      if use == .source, path.hasPrefix("tc://files/") { return .download }
      return .notMine
    }

    func download(_ path: String, into temp: URL, _ step: any StepContext) async throws -> URL {
      let name = String(path.dropFirst("tc://files/".count))
      let file = temp.appending(path: name)
      try await step.work("download \(path)") {
        try "tc \(name)\n".write(to: file, atomically: true, encoding: .utf8)
      }
      return file
    }
  }

  /// The editor for `EDIT --shout <file>`: upper-cases the file.
  struct ShoutEditor: WrappaEditor {
    func body(_ step: any StepContext, editing edit: EditorUse) async throws {
      let target = edit.target
      try await step.work("shout \(target)") {
        let file = try step.tree().appending(path: target)
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.uppercased().write(to: file, atomically: true, encoding: .utf8)
      }
    }
  }

  /// The mount type `scratch`: a folder holding a file `scratch`, while it's in place.
  struct Scratch: WrappaMountType {
    static let name = "scratch"
    static let usableIn: Set<Use> = [.build, .launch]

    @Option(name: "target", kind: .text(.appRelativePath)) var target: String

    init() {}

    var writes: [String] { [target] }

    func place(_ step: any StepContext) async throws {
      let target = target
      try await step.work("make scratch \(target)") {
        let folder = try step.tree().appending(path: target)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "scratch\n".write(
          to: folder.appending(path: "scratch"), atomically: true, encoding: .utf8)
      }
    }

    func remove(_ step: any StepContext) async throws {
      let target = target
      try await step.work("remove scratch \(target)") {
        try FileManager.default.removeItem(at: try step.tree().appending(path: target))
      }
    }
  }

  /// The watchable `TICKS`: triggers `tick` from 1 to its count, then waits to be
  /// unwatched.
  struct Ticks: WrappaWatchable {
    static let keyword = "TICKS"
    static let fields: [String: Schema] = ["tick": .integer]

    @Argument(name: "count", kind: .integer) var count: Int

    init() {}

    func watch(_ watching: Watching) async throws {
      for tick in 1...max(count, 1) {
        try await watching.trigger(["tick": .number(Double(tick))])
      }
      while true { try await Task.sleep(for: .seconds(3600)) }
    }
  }

  /// The watchable `REACHES <program>`: asks for the program, which it declares it needs
  /// only `true` of, then triggers `program` with it and waits to be unwatched. Served
  /// in-process, it asks its held context, which refuses any other at build; as a
  /// program, its sandbox would hold it, so it asks nothing.
  struct Reaches: WrappaWatchable {
    static let keyword = "REACHES"
    static let fields: [String: Schema] = ["program": .text]
    static let needs: JSONValue = ["fs-access": [["program": "true"]]]

    @Argument(name: "program") var program: String

    init() {}

    func watch(_ watching: Watching) async throws {
      try await watching.held?.fsAccess(program: program)
      try await watching.trigger(["program": .string(program)])
      while true { try await Task.sleep(for: .seconds(3600)) }
    }
  }

  /// The tool `fail`: fails, saying so.
  struct FailTool: WrappaTool {
    static let name = "fail"
    static let returns: Schema? = .text

    func run(_ tool: ToolContext) async throws -> JSONValue {
      throw Refusal("testcore's fail tool failed, as it always does")
    }
  }

  /// The tool `echo`: its word, in upper case with `--shout`.
  struct EchoTool: WrappaTool {
    static let name = "echo"
    static let returns: Schema? = .text

    @Option(name: "shout") var shout = false
    @Argument(name: "word") var word: String

    init() {}

    func run(_ tool: ToolContext) async throws -> JSONValue {
      .string(shout ? word.uppercased() : word)
    }
  }
#endif
