import ArgumentParser
import Foundation

/// The `wrappa` command. Every command parses its arguments, calls the package and
/// prints what comes back. See docs/cli.md.
struct WrappaCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "wrappa",
    abstract: "Builds macOS apps from Wrappfiles.",
    subcommands: [
      Lint.self, Plan.self, Build.self, Fmt.self, Store.self, Clean.self, Hash.self, Module.self,
    ]
  )
}

/// A command `main` runs, asynchronously. (Through `any AsyncParsableCommand`, Swift
/// picks `ParsableCommand`'s synchronous `run()`, so `main` looks for this instead.)
protocol WrappaRunnable: ParsableCommand {
  func execute() async throws
}

/// What a command that isn't written yet does: says so, and fails.
protocol NotImplemented: WrappaRunnable {}

extension NotImplemented {
  func execute() async throws {
    FileHandle.standardError.write(Data("error: not implemented\n".utf8))
    throw ExitCode(ExitCodes.failed)
  }
}

/// The options `lint`, `plan` and `build` share (docs/cli.md § "wrappa plan").
struct PlanningOptions: ParsableArguments {
  @Argument(help: "The Wrappfile.") var wrappfile: String

  @Option(help: "The stage to build. Without it, the file's top-level steps are built.")
  var target: String?

  @Option(name: .customLong("input"), help: "An input's value, as <name>=<value>. Repeatable.")
  var inputs: [String] = []

  @Option(
    name: .customLong("allow-path"),
    help: "A folder or file outside the app the build may read, or * for any. Repeatable.")
  var allowPaths: [String] = []

  @Option(
    name: .customLong("allow-net-req"),
    help: "A URL the build may request, with everything beneath it, a host, or *. Repeatable.")
  var allowNetRequests: [String] = []
}

enum PlanFormat: String, ExpressibleByArgument, CaseIterable {
  case plain, json
}

struct Lint: NotImplemented {
  static let configuration = CommandConfiguration(
    abstract: "Checks a Wrappfile, planning its target, without building it.")
  @OptionGroup var planning: PlanningOptions
}

struct Plan: NotImplemented {
  static let configuration = CommandConfiguration(
    abstract: "Prints what building a stage would run.")
  @OptionGroup var planning: PlanningOptions
  @Option(help: "The plan as text, a step a line, or as one JSON document.")
  var format: PlanFormat = .plain
}

struct Build: NotImplemented {
  static let configuration = CommandConfiguration(abstract: "Builds a stage into an app.")
  @OptionGroup var planning: PlanningOptions
  @Option(help: "Where the app is written.") var out: String
  @Option(name: .customLong("app-id"), help: "The app's id, over APP --default-id.")
  var appID: String?
  @Option(help: "The app's icon, an .icns, over APP --icon.") var icon: String?
  @Option(help: "A code-signing identity to sign with, rather than ad hoc.") var sign: String?
  @Option(help: "Which layers the build uses: all or off.") var cache: String = "all"
  @Option(name: .customLong("lock-wait"), help: "How long a step waits for a store's lock.")
  var lockWait: String?
  @Flag(help: "Replace whatever is at --out, whatever its id.") var force = false
  @Option(help: "Print the build's events as they happen: plain or json.")
  var events: PlanFormat?
}

struct Fmt: NotImplemented {
  static let configuration = CommandConfiguration(abstract: "Writes Wrappfiles in the one style.")
  @Argument(help: "Files or folders to format.") var paths: [String]
  @Flag(help: "Change nothing; fail if any file isn't formatted.") var check = false
  @Option(
    name: .customLong("allow-path"),
    help: "A folder or file fmt may read to find a signature. Repeatable.")
  var allowPaths: [String] = []
}

/// A command with subcommands, which needs one: without it, the command line is wrong.
protocol CommandGroup: WrappaRunnable {}

extension CommandGroup {
  func execute() async throws {
    throw ValidationError("missing subcommand")
  }
}

struct Store: CommandGroup {
  static let configuration = CommandConfiguration(
    abstract: "Lists and removes stores.", subcommands: [List.self, Remove.self])

  struct List: NotImplemented {
    static let configuration = CommandConfiguration(abstract: "Lists the stores on the Mac.")
  }

  struct Remove: NotImplemented {
    static let configuration = CommandConfiguration(abstract: "Removes a store.")
    @Argument(help: "The store's key.") var key: String
    @Option(help: "One app's store shared by its app.") var app: String?
    @Flag(name: .customLong("all-apps"), help: "That key's store for every app.") var allApps =
      false
    @Flag(help: "The store shared by key.") var shared = false
    @Option(help: "keep or cache, when both have the key.") var retention: String?
  }
}

struct Clean: CommandGroup {
  static let configuration = CommandConfiguration(
    abstract: "Removes what builds keep.", subcommands: [Layers.self])

  struct Layers: NotImplemented {
    static let configuration = CommandConfiguration(
      abstract: "Removes every layer, or prunes them.")
    @Flag(help: "Remove only the layers the pruning policy would.") var prune = false
  }
}

struct Hash: NotImplemented {
  static let configuration = CommandConfiguration(
    abstract: "Prints a folder's or file's checksum, for ADD --checksum.")
  @Argument(help: "The file or folder.") var path: String
}

/// Its arguments pass through untouched: the module's params come before the tool's
/// name, and what follows is parsed by the tool's own signature (docs/cli.md § "wrappa module").
struct Module: WrappaRunnable {
  static let configuration = CommandConfiguration(abstract: "Runs a module's tool.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []

  func execute() async throws {
    // Passing everything through swallows `--help`, so `wrappa module --help` is
    // answered here; a tool's own `--help` comes after the module and the tool.
    if let first = arguments.first, first == "--help" || first == "-h" {
      print(Module.helpMessage())
      return
    }
    if arguments.isEmpty {
      throw ValidationError("missing module")
    }
    FileHandle.standardError.write(Data("error: not implemented\n".utf8))
    throw ExitCode(ExitCodes.failed)
  }
}
