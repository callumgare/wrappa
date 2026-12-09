import ArgumentParser
import Foundation
import Wrappa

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

extension PlanningOptions {
  /// The build the options describe. A relative path is from the current directory, as
  /// any command's is (docs/cli.md § "The `wrappa` CLI").
  func request() throws -> BuildRequest {
    var request = BuildRequest(wrappfile: absolute(wrappfile))
    request.target = target
    for input in inputs {
      guard let equals = input.firstIndex(of: "=") else {
        throw ValidationError("--input \(input) isn't <name>=<value>")
      }
      let name = String(input[..<equals])
      // docs/cli.md § "wrappa plan" - an input is given once.
      guard request.inputs[name] == nil else {
        throw ValidationError("--input \(name) is given twice: an input is given once")
      }
      request.inputs[name] = .text(String(input[input.index(after: equals)...]))
    }
    for path in allowPaths {
      if path == "*" {
        request.access.anyPath = true
      } else {
        request.access.paths.append(absolute(path))
      }
    }
    request.access.requests = allowNetRequests
    return request
  }
}

/// A path from the command line, made absolute from the current directory.
func absolute(_ path: String) -> URL {
  URL(fileURLWithPath: path, relativeTo: URL.currentDirectory()).standardizedFileURL
}

/// Runs a library call, printing a failure as the CLI does: `error:` and its reason, a
/// problem naming its file and line, and exit code 1 (docs/cli.md § "The `wrappa` CLI").
func reportingFailure<T>(_ body: () async throws -> T) async throws -> T {
  do {
    return try await body()
  } catch let error as WrappaError {
    if error.problems.isEmpty {
      FileHandle.standardError.write(Data("error: \(error.summary)\n".utf8))
    } else {
      for problem in error.problems {
        let place = problem.location.map { "\($0.file):\($0.line):\($0.column): " } ?? ""
        FileHandle.standardError.write(Data("\(place)error: \(problem.message)\n".utf8))
      }
    }
    for line in error.lastLines {
      FileHandle.standardError.write(Data("  | \(line)\n".utf8))
    }
    throw ExitCode(ExitCodes.failed)
  } catch let error as ExitCode {
    throw error
  } catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    throw ExitCode(ExitCodes.failed)
  }
}

struct Lint: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "Checks a Wrappfile, planning its target, without building it.")
  @OptionGroup var planning: PlanningOptions

  /// Prints each problem and warning naming its file and line, and fails (1) on an error;
  /// warnings alone pass (docs/cli.md § "wrappa lint").
  func execute() async throws {
    let wrappa = try Wrappa()
    let request = try planning.request()
    let report = try await reportingFailure { try await wrappa.lint(request) }
    for (problem, level) in report.problems.map({ ($0, "error") })
      + report.warnings.map({ ($0, "warning") })
    {
      let place = problem.location.map { "\($0.file):\($0.line):\($0.column): " } ?? ""
      FileHandle.standardError.write(Data("\(place)\(level): \(problem.message)\n".utf8))
    }
    for use in report.unchecked {
      let place = "\(use.location.file):\(use.location.line):\(use.location.column): "
      FileHandle.standardError.write(
        Data("\(place)note: \(use.keyword) isn't checked: \(use.reason)\n".utf8))
    }
    if !report.passed {
      throw ExitCode(ExitCodes.failed)
    }
  }
}

struct Plan: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "Prints what building a stage would run.")
  @OptionGroup var planning: PlanningOptions
  @Option(help: "The plan as text, a step a line, or as one JSON document.")
  var format: PlanFormat = .plain

  func execute() async throws {
    let wrappa = try Wrappa()
    let request = try planning.request()
    let plan = try await reportingFailure { try await wrappa.plan(request) }
    switch format {
    case .plain: print(plan.text, terminator: "")
    case .json: print(String(decoding: try plan.jsonData(), as: UTF8.self))
    }
  }
}

struct Build: WrappaRunnable {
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

  func execute() async throws {
    if sign != nil || cache != "all" || lockWait != nil {
      // A well-formed command wrappa can't do yet fails (1), not a wrong command line (2).
      FileHandle.standardError.write(
        Data("error: --sign, --cache and --lock-wait come with M3\n".utf8))
      throw ExitCode(ExitCodes.failed)
    }
    var request = try planning.request()
    request.destination = .init(
      absolute(out), replacing: force ? .anything : .sameBundleID)
    request.app.id = appID
    request.app.icon = icon.map(absolute)
    let wrappa = try Wrappa()
    let events = self.events
    _ = try await reportingFailure {
      try await wrappa.build(request) { event in
        switch events {
        case .json?: print(event.json.jsonText)
        case .plain?: print(EventText.line(event))
        case nil: break
        }
      }
    }
  }
}

/// The builder's events as `--events plain` prints them, a line each
/// (docs/cli.md § "wrappa build").
enum EventText {
  static func line(_ event: BuildEvent) -> String {
    let step = event.step.map { $0.label + " " } ?? ""
    switch event.kind {
    case .stepStarted:
      // As Docker names a step: `#5 [game 3/7] RUN ./install.sh`.
      let text = event.fields["text"]?.stringValue
      return (event.step?.label ?? "")
        + (text.map { " " + $0.dropFirst((event.step?.keyword.count ?? 0)) } ?? "")
    case .output:
      return "\(step)| \(event.fields["line"]?.stringValue ?? "")"
    case .stepFinished:
      return "\(step)\(event.fields["outcome"]?.stringValue ?? "")"
    default:
      let detail = event.fields.filter { $0.key != "step" }.sorted { $0.key < $1.key }
        .map { "\($0.key)=\($0.value)" }.joined(separator: " ")
      return "\(step)\(event.kind)\(detail.isEmpty ? "" : " " + detail)"
    }
  }
}

struct Fmt: WrappaRunnable {
  static let configuration = CommandConfiguration(abstract: "Writes Wrappfiles in the one style.")
  @Argument(help: "Files or folders to format.") var paths: [String]
  @Flag(help: "Change nothing; fail if any file isn't formatted.") var check = false
  @Option(
    name: .customLong("allow-path"),
    help: "A folder or file fmt may read to find a signature. Repeatable.")
  var allowPaths: [String] = []

  /// Formats each file in place, or with `--check` names each that isn't formatted;
  /// either fails (1) when a file can't be read or parsed, and `--check` when any isn't
  /// formatted (docs/cli.md § "wrappa fmt").
  func execute() async throws {
    let wrappa = try Wrappa()
    var access = BuildRequest.Access()
    for path in allowPaths {
      if path == "*" { access.anyPath = true } else { access.paths.append(absolute(path)) }
    }
    var (files, failed) = Self.files(paths)
    for (shown, url) in files {
      do {
        let text = try String(contentsOf: url, encoding: .utf8)
        let result = try await reportingFailure {
          try await wrappa.format(text, file: shown, access: access)
        }
        for note in result.notes {
          let place = note.location.map { "\($0.file):\($0.line):\($0.column): " } ?? ""
          FileHandle.standardError.write(Data("\(place)note: \(note.message)\n".utf8))
        }
        guard result.text != text else { continue }
        if check {
          print(shown)
          failed = true
        } else {
          // A link is written through to its target, and kept.
          try result.text.write(
            to: url.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
        }
      } catch is ExitCode {
        failed = true
      } catch {
        FileHandle.standardError.write(
          Data("error: \(shown): \(error.localizedDescription)\n".utf8))
        failed = true
      }
    }
    if failed { throw ExitCode(ExitCodes.failed) }
  }

  /// The files the paths name, each with the path it's shown by: a file as given, and a
  /// folder searched, with the folders inside it, for files named `Wrappfile` or ending
  /// in `.wrappfile`, hidden ones left out; and whether a path named nothing, which is
  /// reported, the rest carrying on.
  static func files(_ paths: [String]) -> ([(String, URL)], missing: Bool) {
    var files: [(String, URL)] = []
    var missing = false
    let manager = FileManager.default
    for path in paths {
      let url = absolute(path)
      var isFolder: ObjCBool = false
      guard manager.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isFolder)
      else {
        FileHandle.standardError.write(Data("error: \(path): no such file or folder\n".utf8))
        missing = true
        continue
      }
      guard isFolder.boolValue else {
        files.append((path, url))
        continue
      }
      let base = url.resolvingSymlinksInPath().standardizedFileURL
      let basePath = base.path(percentEncoded: false)
      var found: [String] = []
      let walk = manager.enumerator(
        at: base, includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles, .skipsPackageDescendants])
      while let file = walk?.nextObject() as? URL {
        let name = file.lastPathComponent
        var isDirectory: ObjCBool = false
        // A link to a file counts, as the file it leads to is what's formatted.
        guard name == "Wrappfile" || name.hasSuffix(".wrappfile"),
          manager.fileExists(atPath: file.path(percentEncoded: false), isDirectory: &isDirectory),
          !isDirectory.boolValue
        else { continue }
        let full = file.standardizedFileURL.path(percentEncoded: false)
        guard full.hasPrefix(basePath) else { continue }
        found.append(String(full.dropFirst(basePath.count)).trimmingPrefix("/").description)
      }
      let prefix = path == "." ? "" : path.hasSuffix("/") ? path : path + "/"
      for relative in found.sorted() {
        files.append((prefix + relative, url.appending(path: relative)))
      }
    }
    return (files, missing)
  }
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

/// `sha256:<hash>`, ready to paste into `ADD --checksum`: a file's bytes, or a folder's
/// NAR serialisation (docs/cli.md § "wrappa hash").
struct Hash: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "Prints a folder's or file's checksum, for ADD --checksum.")
  @Argument(help: "The file or folder.") var path: String

  func execute() async throws {
    let checksum = try await reportingFailure { try await Checksum.of(absolute(path)) }
    print(checksum)
  }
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
