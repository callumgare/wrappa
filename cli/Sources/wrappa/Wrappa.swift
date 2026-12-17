import ArgumentParser
import Foundation
import Synchronization
import Wrappa

/// The `wrappa` command. Every command parses its arguments, calls the package and
/// prints what comes back. See docs/cli.md.
struct WrappaCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "wrappa",
    abstract: "Builds macOS apps from .wap files.",
    // docs/cli.md § "The version" - wrappa's version and its builder's revision.
    version: "wrappa \(Wrappa.version) (builder revision \(Wrappa.builderRevision))",
    subcommands: [
      Lint.self, Plan.self, Build.self, Fmt.self, Store.self, Clean.self, Hash.self, Module.self,
      Lsp.self,
    ]
  )
}

/// A command `main` runs, asynchronously. (Through `any AsyncParsableCommand`, Swift
/// picks `ParsableCommand`'s synchronous `run()`, so `main` looks for this instead.)
protocol WrappaRunnable: ParsableCommand {
  func execute() async throws
}

/// The options `lint`, `plan` and `build` share (docs/cli.md § "wrappa plan").
struct PlanningOptions: ParsableArguments {
  @Argument(help: "The .wap file.") var file: String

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
    var request = BuildRequest(file: absolute(file))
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

/// A problem's line, ShellCheck-style: where it is, its level and its check's id, then its
/// message (`app.wap:4:1: error[path-not-allowed]: …`); a problem with no place starts at
/// its level, and one no check found has no id (docs/cli.md § "Check ids").
func problemLine(
  level: String, check: String?, message: String, file: String?, line: Int?, column: Int?
) -> String {
  var place = ""
  if let file {
    place = file + (line.map { ":\($0)" } ?? "") + (column.map { ":\($0)" } ?? "") + ": "
  }
  let id = check.map { $0.isEmpty ? "" : "[\($0)]" } ?? ""
  return "\(place)\(level)\(id): \(message)"
}

/// A problem's line, as `problemLine` writes one.
func problemLine(_ problem: Problem, level: String) -> String {
  problemLine(
    level: level, check: problem.check, message: problem.message, file: problem.location?.file,
    line: problem.location?.line, column: problem.location?.column)
}

/// Runs a library call, printing a failure as the CLI does: `error:` and its reason, a
/// problem with its check's id and its file and line, and exit code 1 (docs/cli.md
/// § "The `wrappa` CLI").
func reportingFailure<T>(_ body: () async throws -> T) async throws -> T {
  do {
    return try await body()
  } catch let error as WrappaError {
    if error.problems.isEmpty {
      FileHandle.standardError.write(Data("error: \(error.summary)\n".utf8))
    } else {
      for problem in error.problems {
        FileHandle.standardError.write(Data((problemLine(problem, level: "error") + "\n").utf8))
      }
    }
    for line in error.lastLines {
      FileHandle.standardError.write(Data("  | \(line)\n".utf8))
    }
    throw ExitCode(ExitCodes.failed)
  } catch let error as ExitCode {
    throw error
  } catch let interrupted as Interrupted {
    // docs/cli.md § "Stopping a build" - cancelled and cleaned up, exiting 128 + signal.
    FileHandle.standardError.write(Data("error: cancelled\n".utf8))
    throw ExitCode(ExitCodes.interrupted(by: interrupted.signal))
  } catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    throw ExitCode(ExitCodes.failed)
  }
}

struct Lint: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "Checks a .wap file, planning its target, without building it.")
  @OptionGroup var planning: PlanningOptions

  /// Prints each problem and warning naming its file and line, and fails (1) on an error;
  /// warnings alone pass (docs/cli.md § "wrappa lint").
  func execute() async throws {
    let wrappa = try makeWrappa()
    let request = try planning.request()
    let report = try await reportingFailure { try await wrappa.lint(request) }
    for (problem, level) in report.problems.map({ ($0, "error") })
      + report.warnings.map({ ($0, "warning") })
    {
      FileHandle.standardError.write(Data((problemLine(problem, level: level) + "\n").utf8))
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
    let wrappa = try makeWrappa()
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
  @Option(
    help:
      "What it prints as it builds, on stderr: auto (tty on a terminal, else plain), plain, tty, quiet (the app's path on stdout), none or json."
  )
  var progress: ProgressMode = .auto

  func execute() async throws {
    guard let cachePolicy = BuildRequest.Cache(rawValue: cache) else {
      throw ValidationError("--cache is all or off, not \(cache)")
    }
    let wait = try lockWait.map { text in
      guard let wait = BuildRequest.duration(text) else {
        throw ValidationError("--lock-wait \(text) isn't a duration: write it as 30s or 1h30m")
      }
      return wait
    }
    var request = try planning.request()
    if let wait { request.lockWait = wait }
    request.cache = cachePolicy
    request.destination = .init(
      absolute(out), replacing: force ? .anything : .sameBundleID)
    request.app.id = appID
    request.app.icon = icon.map(absolute)
    // docs/cli.md § "Signing" - with an identity, the hardened runtime and a timestamp.
    if let sign { request.signing = .identity(sign) }
    // docs/cli.md § "Progress" - auto is tty on a terminal, plain anywhere else.
    let mode = progress.resolved(
      stderrIsTerminal: isatty(STDERR_FILENO) != 0,
      term: ProcessInfo.processInfo.environment["TERM"])
    request.outputEvents = mode.showsOutput
    let wrappa = try makeWrappa()
    let printer = makeProgressPrinter(mode)
    let installed = Mutex<String?>(nil)
    let built = request
    // docs/cli.md § "Stopping a build" - a signal cancels the build, which stops its
    // processes and cleans up before the CLI exits.
    do {
      _ = try await reportingFailure {
        // The progress ends before a failure is printed after it.
        do {
          let app = try await Interrupts.cancelling {
            try await wrappa.build(built) { event in
              if event.kind == .installed {
                installed.withLock { $0 = event.fields["path"]?.stringValue }
              }
              printer.event(event)
            }
          }
          await printer.finish()
          return app
        } catch {
          await printer.finish()
          throw error
        }
      }
    } catch {
      await wrappa.layers.waitForPruning()
      throw error
    }
    // docs/cli.md § "Progress" - quiet prints the app's path, alone, on stdout.
    if mode == .quiet, let path = installed.withLock({ $0 }) { print(path) }
    // docs/building/layers.md § "Build layers" - pruned after each build, in the
    // background: the CLI lets it finish before it exits.
    await wrappa.layers.waitForPruning()
  }
}

struct Fmt: WrappaRunnable {
  static let configuration = CommandConfiguration(abstract: "Writes .wap files in the one style.")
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
    let wrappa = try makeWrappa()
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
  /// folder searched, with the folders inside it, for files ending in `.wap`, hidden
  /// ones left out; and whether a path named nothing, which is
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
        guard name.lowercased().hasSuffix(".wap"),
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
