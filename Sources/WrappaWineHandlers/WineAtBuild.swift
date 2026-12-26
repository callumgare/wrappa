import Darwin
import Foundation
import WineKit
import WrappaExtensionKit

/// Running Wine's programs at build: each in the step's sandbox, with the rules Wine's
/// server and the window server need beside it, which only a core module's runner is
/// given (docs/modules/wine/running-programs.md § "Running programs" - in a build, each Wine program runs
/// in the step's sandbox).
struct WineAtBuild: Sendable {
  let step: any StepContext
  let installation: WineInstallation
  let environment: [String: String]
  let runner: any WineProgramRunner

  /// The gstreamer-build store, which a Wine step at build needs
  /// (docs/modules/wine.md § "Its stores").
  static let gstreamerStore = "store://gstreamer-build"

  /// Declares what a Wine step needs, when it's planned.
  static func declareNeeds(_ step: any StepContext) async throws {
    _ = try await step.store(gstreamerStore, write: true, rebuildOnContentsChange: false)
  }

  /// Wine in the step's tree, for its work.
  static func make(_ step: any StepContext, version: WineVersion) async throws -> WineAtBuild {
    let installation = WineTree.installation(try step.tree(), version: version)
    let store = try await step.store(
      gstreamerStore, write: true, rebuildOnContentsChange: false)
    var inherited = (step as? any CoreModuleStepContext)?.environment ?? [:]
    for name in inherited.keys where name.hasPrefix("WRAPPA_TEST_") {
      inherited[name] = nil
    }
    let environment = WineEnvironment.make(
      for: installation, inherited: inherited, gstreamerStore: store)
    let runner: any WineProgramRunner =
      (step as? any CoreModuleStepContext).map {
        StepWineRunner(step: $0, rules: rules(for: version.has))
      } ?? PlainWineProgramRunner()
    return WineAtBuild(
      step: step, installation: installation, environment: environment, runner: runner)
  }

  /// Wine's server, told to end (`wineserver -k`, `-k9`) and waited for (`-w`) from outside
  /// the step's sandbox: each of Wine's programs at build has a sandbox of its own, which
  /// may signal only its own processes, so a `wineserver -k` in one never reaches the
  /// server another started (docs/internals/wine.md § "Shutting Wine down" - at build,
  /// outside the step's sandbox).
  var server: WineServer {
    WineServer(
      installation: installation, runner: PlainWineProgramRunner(), environment: environment)
  }

  func log(_ line: String) {
    (step as? any CoreModuleStepContext)?.log(line)
  }

  /// Runs one of Wine's programs to its end, with no limit: its exit status. `started`
  /// is told its pid once it has started. Cancelled, the program is ended and it throws.
  @discardableResult
  func run(
    _ executable: URL, _ arguments: [String], output: URL? = nil,
    started: (@Sendable (Int32) async throws -> Void)? = nil
  ) async throws -> Int32 {
    guard let started else {
      let program = try await runner.start(
        WineProgramLaunch(
          executable: executable, arguments: arguments, environment: environment,
          workingFolder: installation.contents, output: output))
      let status = await program.wait(until: .distantFuture)
      try Task.checkCancellation()
      return status ?? -1
    }
    // A process's program must still be running when wrappa is told of it, and a quick
    // one may not be: so it's held at its start, a shell waiting for a file in the tree
    // and then replaced by the program (`exec`, the same pid), until it has been told.
    let go = installation.prefix.appending(path: ".wrappa-go-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: go) }
    var held = environment
    held["WRAPPA_WINE_GO"] = go.path(percentEncoded: false)
    let program = try await runner.start(
      WineProgramLaunch(
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: [
          "-c",
          #"while [ ! -e "$WRAPPA_WINE_GO" ]; do sleep 0.02; done; unset WRAPPA_WINE_GO; exec "$0" "$@""#,
          executable.path(percentEncoded: false),
        ] + arguments,
        environment: held, workingFolder: installation.contents, output: output))
    do {
      try await started(program.processIdentifier)
      try Data().write(to: go)
    } catch {
      await program.end()
      throw error
    }
    let status = await program.wait(until: .distantFuture)
    try Task.checkCancellation()
    return status ?? -1
  }

  /// Shuts Wine down, logging what it came to. It fails when the prefix holds a registry
  /// save Wine never finished, which would leave the prefix without its registry
  /// (docs/internals/wine.md § "Shutting Wine down" - a save cut short fails the step).
  func shutDown() async throws {
    let report = try await server.shutDown()
    if !report.killed.isEmpty {
      log("Wine's programs killed as it shut down: \(report.killed.joined(separator: ", "))")
    }
    let unsaved = Self.unfinishedRegistrySaves(in: installation.prefix)
    if !unsaved.isEmpty {
      throw step.refuse(
        "Wine was stopped while it saved its registry (\(unsaved.joined(separator: ", ")) in "
          + "the prefix), so the prefix's registry is incomplete")
    }
  }

  /// The files a registry save Wine never finished leaves in a prefix: Wine writes each of
  /// its `.reg` files to `reg<pid><count>.tmp`, in hex, then renames it.
  static func unfinishedRegistrySaves(in prefix: URL) -> [String] {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: prefix.path(percentEncoded: false)))
      ?? []
    return names.filter { $0.wholeMatch(of: /reg[0-9a-f]+\.tmp/) != nil }.sorted()
  }

  // MARK: The sandbox

  /// docs/internals/wine.md § "The sandbox's rules" - its server's rules: its folder under
  /// /private/tmp, unix sockets there, Mach names starting with it, and, for a version
  /// with msync, its `wine-…`.
  static func serverRules(for features: Set<WineFeature>) -> String {
    let uid = getuid()
    var rules = """
      (allow file-read* file-write* file-test-existence (subpath "/private/tmp/.wine-\(uid)"))
      (allow system-socket (socket-domain AF_UNIX))
      (allow network-bind (local unix-socket (subpath "/private/tmp/.wine-\(uid)")))
      (allow network-outbound (remote unix-socket (subpath "/private/tmp/.wine-\(uid)")))
      (allow mach-register mach-lookup (global-name-prefix "/tmp/.wine-\(uid)/"))
      """
    if features.contains(.msync) {
      rules += "\n(allow mach-register mach-lookup (global-name-prefix \"wine-\"))"
    }
    return rules
  }

  /// docs/internals/wine.md § "The sandbox's rules" - what a program that may show a
  /// window needs.
  static let windowServerRules = """
    (allow mach-lookup)
    (allow iokit-open (iokit-user-client-class
      "IOSurfaceRootUserClient" "AGXDeviceUserClient" "AGXSharedUserClient" "IOAccelerator"
      "AppleGraphicsControlClient" "IOFramebufferSharedUserClient"
      "AppleMGPUPowerControlClient" "RootDomainUserClient" "IOHIDParamUserClient"))
    (allow ipc-posix-shm
      (ipc-posix-name-prefix "wine") (ipc-posix-name-prefix "/wine")
      (ipc-posix-name "apple.shm.notification_center") (ipc-posix-name-prefix "apple.cfprefs.")
      (ipc-posix-name "com.apple.AppleDatabaseChanged"))
    """

  /// Every rule a Wine program at build is given, for a version with these features.
  static func rules(for features: Set<WineFeature>) -> String {
    serverRules(for: features) + "\n" + windowServerRules
  }

  // MARK: The server's socket

  /// Where Wine's server for a prefix keeps its socket: its folder under
  /// `/private/tmp/.wine-<uid>/`, named by the prefix folder's device and inode in hex
  /// (docs/internals/wine.md § "Starting a server").
  static func serverSocket(for prefix: URL) -> URL? {
    var status = stat()
    guard stat(prefix.path(percentEncoded: false), &status) == 0 else { return nil }
    let folder = String(
      format: "server-%llx-%llx", UInt64(UInt32(bitPattern: status.st_dev)),
      UInt64(status.st_ino))
    return URL(fileURLWithPath: "/private/tmp/.wine-\(getuid())/\(folder)/socket")
  }
}

/// Starts Wine's programs through the step: in its sandbox, with Wine's rules added.
struct StepWineRunner: WineProgramRunner {
  let step: any CoreModuleStepContext
  /// `WineAtBuild.rules(for:)`, for the version laid in.
  let rules: String

  func start(_ launch: WineProgramLaunch) async throws -> any RunningWineProgram {
    let started = try await step.startProgram(
      launch.executable.path(percentEncoded: false), arguments: launch.arguments,
      environment: launch.environment,
      options: CoreProgramOptions(sandboxRules: rules, output: launch.output))
    return StepWineProgram(started)
  }
}

/// A Wine program the step started: its end read as it comes.
final class StepWineProgram: RunningWineProgram, @unchecked Sendable {
  let processIdentifier: pid_t
  private let lock = NSLock()
  private var status: Int32?

  init(_ started: CoreStartedProgram) {
    processIdentifier = started.pid
    Task { [weak self] in
      let ended = await started.exit()
      self?.lock.withLock { self?.status = ended }
    }
  }

  var exitStatus: Int32? { lock.withLock { status } }

  func signal(_ signal: Int32) {
    if exitStatus == nil { _ = kill(processIdentifier, signal) }
  }
}
