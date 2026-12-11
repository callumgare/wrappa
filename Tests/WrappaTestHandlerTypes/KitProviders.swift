// The test handler's kit types for the extension points other than an instruction, each a
// WrappaExtensionKit protocol of its own, served by the one program beside the
// instructions in KitTypes.swift (docs/extensions/executable-handlers.md
// § "WrappaExtensionKit"). The handlers/kit-* cases' expected answers are written from what
// each declares or does:
//
// - the tool `echo` (revision "test-handler-1"): `--shout` (bool) and one argument, `word`
//   (text); returns text: the word (upper case with `--shout`), a space, and the module's
//   `account` param (`nobody` without one), and `, temp` when it was given a temp folder
//   that's there.
// - the watchable `TICKS`: one argument, `count` (an integer), and the field `tick` (an
//   integer); watching, it triggers `{"tick": 1}` up to `{"tick": <count>}`, each once
//   the last is answered, then waits to be unwatched.
// - the mount type `scratch` (build and launch): the settings `target` (a path in the
//   app, required) and `size` (an integer, 1 by default); writes its target; its place
//   step is labelled "make scratch <target>", declares the program `ditto`, and makes its
//   target a folder in the tree; its remove step, "remove scratch <target>", removes it.
// - the editor (no name): with the option `upper`, one execute step, "upper-case
//   <target>", which upper-cases its target in the tree, creating it empty with `create`;
//   with any other, it refuses: `the test editor takes --upper only`.
// - the unpacker (no name): an archive is its own when its name ends `.tst`; one step,
//   "unpack <source>", declaring the program `ditto`, which copies the source to the
//   destination in the tree.
// - the path scheme `mem`: `mem://app/<path>` used in the app is `Resources/<path>`;
//   `mem://files/<path>` read from is its own to download, declaring the URL
//   `https://mem.example.com/` and the program `ditto`, and downloaded as a file named
//   `<path>` in temp, holding `mem <path>`; anything else isn't its own.
// - the command runner (no name): `shout <words>` is rewritten to `echo <WORDS>`;
//   `count <n>` is its own, one execute step, "count to <n>", marked the process when
//   it's run as one, with `ready` and the stop input `{"stop": "count"}`; anything else
//   isn't its own. Its stop answers once it's done nothing.
import Foundation
import WrappaExtensionKit

#if M5G_PENDING
  /// The provider types, beside the instructions, that the program serves.
  let providerTypes: [any WrappaHandler.Type] = [
    EchoTool.self, Ticks.self, ScratchMount.self, TestEditor.self, TestUnpacker.self,
    MemScheme.self, TestRunner.self,
  ]

  public struct EchoTool: WrappaTool {
    public static let name = "echo"
    public static let returns: Schema? = .text
    public static let revision: String? = "test-handler-1"

    @Option(name: "shout") var shout = false
    @Argument(name: "word") var word: String

    public init() {}

    public func run(_ tool: ToolContext) async throws -> JSONValue {
      let account = tool.params["account"]?.stringValue ?? "nobody"
      let temp =
        FileManager.default.fileExists(atPath: tool.temp.path(percentEncoded: false))
        ? ", temp" : ""
      return .string("\(shout ? word.uppercased() : word) \(account)\(temp)")
    }
  }

  public struct Ticks: WrappaWatchable {
    public static let keyword = "TICKS"
    public static let fields: [String: Schema] = ["tick": .integer]

    @Argument(name: "count", kind: .integer) var count: Int

    public init() {}

    public func watch(_ watching: Watching) async throws {
      for tick in 1...max(count, 1) {
        try await watching.trigger(["tick": .number(Double(tick))])
      }
    }
  }

  public struct ScratchMount: WrappaMountType {
    public static let name = "scratch"
    public static let usableIn: Set<Use> = [.build, .launch]

    @Option(name: "target", kind: .text(.wrappRelativePath)) var target: String
    @Option(name: "size") var size = 1

    public init() {}

    public var writes: [String] { [target] }

    public func place(_ step: any StepContext) async throws {
      try await step.fsAccess(program: "ditto")
      let target = target
      try await step.work("make scratch \(target)") {
        try FileManager.default.createDirectory(
          at: try step.tree().appending(path: target), withIntermediateDirectories: true)
      }
    }

    public func remove(_ step: any StepContext) async throws {
      let target = target
      try await step.work("remove scratch \(target)") {
        try FileManager.default.removeItem(at: try step.tree().appending(path: target))
      }
    }
  }

  public struct TestEditor: WrappaEditor {
    public init() {}

    public func body(_ step: any StepContext, editing edit: EditorUse) async throws {
      guard edit.options.map(\.name) == ["upper"] else {
        throw step.refuse("the test editor takes --upper only")
      }
      try await step.work("upper-case \(edit.target)") {
        let file = try step.tree().appending(path: edit.target)
        if edit.create && !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
        {
          try Data().write(to: file)
        }
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.uppercased().write(to: file, atomically: true, encoding: .utf8)
      }
    }
  }

  public struct TestUnpacker: WrappaUnpacker {
    public init() {}

    public static func matches(_ file: URL, name: String) async throws -> Bool {
      name.hasSuffix(".tst")
    }

    public func body(_ step: any StepContext, unpacking: Unpacking) async throws {
      try await step.fsAccess(program: "ditto")
      try await step.work("unpack \(unpacking.source)") {
        let destination = try step.tree().appending(path: unpacking.destination)
        try FileManager.default.createDirectory(
          at: destination, withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: unpacking.source)
        try FileManager.default.copyItem(
          at: source, to: destination.appending(path: source.lastPathComponent))
      }
    }
  }

  public struct MemScheme: WrappaPathScheme {
    public static let name = "mem"

    public init() {}

    public func resolve(_ path: String, use: PathUse, context: RequestContext) async throws
      -> PathResolution
    {
      if use == .app, path.hasPrefix("mem://app/") {
        return .path("Resources/" + path.dropFirst("mem://app/".count))
      }
      if use == .source, path.hasPrefix("mem://files/") { return .download }
      return .notMine
    }

    public func download(_ path: String, into temp: URL, _ step: any StepContext) async throws
      -> URL
    {
      try await step.networkAccess("https://mem.example.com/", checksum: nil)
      try await step.fsAccess(program: "ditto")
      let name = String(path.dropFirst("mem://files/".count))
      let file = temp.appending(path: name)
      try await step.work("download \(path)") {
        try "mem \(name)".write(to: file, atomically: true, encoding: .utf8)
      }
      return file
    }
  }

  public struct TestRunner: WrappaCommandRunner {
    public init() {}

    public func resolve(_ command: JSONValue, context: RequestContext) async throws
      -> CommandResolution
    {
      guard let text = command.stringValue else { return .notMine }
      if text.hasPrefix("shout ") {
        return .rewrite(.string("echo " + text.dropFirst("shout ".count).uppercased()))
      }
      if text.hasPrefix("count ") { return .handle }
      return .notMine
    }

    public func body(_ step: any StepContext, running run: CommandUse) async throws {
      let count = run.command.stringValue.map { String($0.dropFirst("count ".count)) } ?? "?"
      if run.process != nil { try await step.process(ready: true, stop: ["stop": "count"]) }
      try await step.work("count to \(count)") {}
    }

    public func stop(_ input: JSONValue, pid: Int32) async throws {}
  }
#else
  let providerTypes: [any WrappaHandler.Type] = []
#endif
