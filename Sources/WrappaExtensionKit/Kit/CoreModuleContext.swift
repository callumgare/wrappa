import Foundation

// What a core module's handlers get that a third party's can't: their work run in-process,
// held to their needs by code rather than a sandbox, and the capabilities only wrappa's own
// code is given (docs/internals/sandbox-and-processes.md § "Core modules" - a core module's
// handlers run inside wrappa, and wrappa's code holds them to their needs). Package
// access, never the kit's public API:
// docs/internals/handlers.md § "What a core module is given".

/// What runs a core module's work's programs, in-process: in the step's sandbox at build,
/// unsandboxed at launch, their output the step's.
/// docs/internals/sandbox-and-processes.md § "Core modules".
package protocol CoreWorkHost: Sendable {
  /// Runs a program, starting in `folder`, and waits for it; its exit status, or 128 plus
  /// the signal that ended it. It's started as the kit's `runProgram` starts one in a
  /// program: `executable` as given (a bare name in `folder`, never looked for on a
  /// `PATH`), with exactly `environment`, but at launch the launch's marker,
  /// `WRAPPA_LAUNCH`, added, how a launch finds a step's processes
  /// (docs/app-runtime.md § "The launch's processes").
  func runProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL
  ) async throws -> Int32
  /// Starts a program as `runProgram` does, but doesn't wait for it.
  func startProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL
  ) async throws -> CoreStartedProgram
  /// Starts a program as `startProgram` does, with what only a core module's work is
  /// given (`CoreProgramOptions`).
  func startProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL,
    options: CoreProgramOptions
  ) async throws -> CoreStartedProgram
  /// A line in the step's log, as a program's standard error is.
  func log(_ line: String)
  /// What a program handler would have been given as its environment, which the
  /// programs its work runs get beneath their own.
  var environment: [String: String] { get }
  /// Says what a launch is waiting for, in its log, or that it no longer waits (`nil`):
  /// only at launch, and only for a wait on the person
  /// (docs/app-runtime.md § "The error window" - what a launch waits for is written to
  /// the log).
  /// Elsewhere it does nothing.
  func waiting(for text: String?) async
  /// Has `body` run once the launch has ended, after its processes have been stopped and
  /// its mounts removed: at launch alone, once for each `key` (a second with the same key
  /// is passed over), so a core module closes what its steps left open for the launch
  /// (docs/modules/wine/prefix.md § "At launch" - at the launch's end, whatever is still open is
  /// closed). Elsewhere it does nothing.
  func atLaunchEnd(_ key: String, _ body: @escaping @Sendable () async -> Void) async
  /// What shows a program's windows as the app's own: wrappa's launcher's, at launch alone
  /// (docs/modules/wine/running-programs.md § "A program's windows in the app's own").
  var windowHost: (any LaunchWindowHost)? { get }
}

/// What a launch is given to run at its end, by key: `CoreWorkHost.atLaunchEnd`.
package typealias CoreLaunchEnd =
  @Sendable (String, @escaping @Sendable () async -> Void) async -> Void

extension CoreWorkHost {
  package func startProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL,
    options: CoreProgramOptions
  ) async throws -> CoreStartedProgram {
    try await startProgram(executable, arguments: arguments, environment: environment, in: folder)
  }
  package var environment: [String: String] { [:] }
  package func waiting(for text: String?) async {}
  package func atLaunchEnd(_ key: String, _ body: @escaping @Sendable () async -> Void) async {}
  package var windowHost: (any LaunchWindowHost)? { nil }
}

/// How a core module's work starts a program beyond what a third party's may: rules added
/// to its sandbox, and a file its output is copied to as well as the step's log.
package struct CoreProgramOptions: Sendable {
  /// Rules in Apple's sandbox profile language, added to the step's at build: what only
  /// a core module's runner is given, such as Wine's server's
  /// (docs/internals/sandbox-and-processes.md § "Core modules").
  package var sandboxRules: String
  /// A file each line of its output and errors is added to.
  package var output: URL?

  package init(sandboxRules: String = "", output: URL? = nil) {
    self.sandboxRules = sandboxRules
    self.output = output
  }
}

/// What a core module's body is given while it's planned, beside a third party's
/// `StepContext`: the whole request's context, its work's environment, and a way to carry
/// values worked out then into its execute step's input
/// (docs/internals/handlers.md § "What a core module is given" - a core module's plan body).
package protocol CorePlanContext: StepContext {
  /// The request's `context`, as sent: `alive`, `platform`, `at` and the rest.
  var requestContext: JSONValue { get }
  /// What its work would be given as its environment: in a debug build, what a test adds.
  var environment: [String: String] { get }
  /// Carries a value into its execute step's input, under `carried`, which its work
  /// reads as `CoreModuleStepContext.carried`, or a runner as its context's `carried`.
  func carry(_ key: String, _ value: JSONValue)
  /// A warning, shown at the use's line in the plan's `warnings` (`handler-warning`),
  /// failing nothing (docs/extensions/protocol/actions.md § "The actions" - warnings).
  func warn(_ message: String)
  /// A warning with a check id of its own (docs/cli.md § "Check ids"), shown at the
  /// use's line, failing nothing: answered as `{"check", "message"}`, which wrappa reads
  /// of a core module's handlers alone, as it does a refusal's check.
  func warn(_ message: String, check: String)
}

/// A core module's refusal with a check id of its own (docs/cli.md § "Check ids"),
/// answered as an `error` with `check` beside it, which wrappa reads of a core module's
/// handlers alone: a third party's refusals are all `refused`.
package struct CoreRefusal: Error, Sendable, CustomStringConvertible {
  package var check: String
  package var message: String

  package init(_ check: String, _ message: String) {
    self.check = check
    self.message = message
  }

  package var description: String { message }
}

/// A program a core module's work started: its pid, and its end.
package struct CoreStartedProgram: Sendable {
  package let pid: Int32
  private let ending: @Sendable () async -> Int32

  package init(pid: Int32, exit: @escaping @Sendable () async -> Int32) {
    self.pid = pid
    ending = exit
  }

  /// Waits for it to end: its exit status, or 128 plus the signal that ended it.
  package func exit() async -> Int32 { await ending() }
}

/// What carries a core module's handler's own requests to wrappa, in-process, with what
/// runs its programs.
package protocol HostingPeer: HandlerPeer {
  var host: any CoreWorkHost { get }
}

/// What a core module's work is given beside a third party's `StepContext`. Only wrappa
/// serves a type with one; a program built from the same source gets a plain context, so
/// its code asks `step as? CoreModuleStepContext` and does without it otherwise.
package protocol CoreModuleStepContext: StepContext {
  /// Starts a program as `runProgram` does, in the step's sandbox at build, without
  /// waiting for it: a command runner's process.
  func startProgram(_ executable: String, arguments: [String], environment: [String: String])
    async throws -> CoreStartedProgram
  /// Starts a program as `startProgram` does, with what only a core module's work is
  /// given.
  func startProgram(
    _ executable: String, arguments: [String], environment: [String: String],
    options: CoreProgramOptions
  ) async throws -> CoreStartedProgram
  /// What its body carried from when it was planned (`CorePlanContext.carry`).
  var carried: [String: JSONValue] { get }
  /// A line in the step's log.
  func log(_ line: String)
  /// What a program handler would have been given as its environment: at launch, the
  /// launch's; at build, its `PATH`, and in a debug build what a test adds.
  var environment: [String: String] { get }
  /// Says what a launch is waiting for, in its log, or that it no longer waits (`nil`):
  /// for a wait on the person, at launch alone
  /// (docs/app-runtime.md § "The error window" - what a launch waits for is written to
  /// the log).
  func waiting(for text: String?) async
  /// `CoreWorkHost.atLaunchEnd`: at launch alone.
  func atLaunchEnd(_ key: String, _ body: @escaping @Sendable () async -> Void) async
  /// `CoreWorkHost.windowHost`: at launch alone, and only in wrappa's launcher.
  var windowHost: (any LaunchWindowHost)? { get }
}

/// A core module's work context: a work context whose reach outside the tree is checked
/// against its step's needs as granted, at build, as its code isn't sandboxed; whose
/// programs run through the host (docs/internals/sandbox-and-processes.md § "Core modules").
final class HeldWorkContext: KitWorkContext, CoreModuleStepContext, @unchecked Sendable {
  private let host: any CoreWorkHost

  init(
    phase: Phase, usedIn: Use, folder: URL?, tree: URL?, granted: JSONValue,
    peer: any HandlerPeer, host: any CoreWorkHost
  ) {
    self.host = host
    super.init(
      phase: phase, usedIn: usedIn, folder: folder, tree: tree, granted: granted, peer: peer)
  }

  /// Held at build: a launch is unsandboxed, as a program's is
  /// (docs/isolation.md § "At launch").
  private var holds: Bool { phase == .build }

  override func fsAccess(_ path: String, checksum: String?) async throws -> URL {
    let url = try await super.fsAccess(path, checksum: checksum)
    guard holds else { return url }
    let wanted = Self.real(url)
    let declared = (grantedItems("fs-access")).compactMap { item -> String? in
      guard let declared = item["path"]?.stringValue else { return nil }
      return Self.real(resolved(declared))
    }
    guard
      declared.contains(where: {
        wanted == $0 || wanted.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/")
      })
    else {
      throw Refusal(
        "its work asked to read \(path), which its step didn't declare (fs-access): a core "
          + "module's code is held to what it declared")
    }
    return url
  }

  override func fsAccess(program: String) async throws {
    guard holds else { return }
    let declared = grantedItems("fs-access").contains {
      $0["program"]?.stringValue == program || $0["found"]?.stringValue == program
    }
    guard declared else {
      throw Refusal(
        "its work asked to run \(program), which its step didn't declare (fs-access): a core "
          + "module's code is held to what it declared")
    }
  }

  override func networkAccess(_ url: String, checksum: String?) async throws {
    guard holds else { return }
    guard grantedItems("network-access").contains(where: { $0["url"]?.stringValue == url }) else {
      throw Refusal(
        "its work asked to reach \(url), which its step didn't declare (network-access): a "
          + "core module's code is held to what it declared")
    }
  }

  /// A store its step's `stores` need doesn't let it write is given to read only: asking
  /// to write it is refused, as the sandbox would refuse the write.
  override func store(_ path: String, write: Bool, rebuildOnContentsChange: Bool)
    async throws -> URL
  {
    let folder = try await super.store(
      path, write: write, rebuildOnContentsChange: rebuildOnContentsChange)
    guard holds, write else { return folder }
    let writable = grantedItems("stores").contains {
      $0["path"]?.stringValue == path && $0["write"] == true
    }
    guard writable else {
      throw Refusal(
        "its work asked to write the store \(path), which its step may only read (stores): "
          + "a core module's code is held to what it declared")
    }
    return folder
  }

  override func runProgram(
    _ executable: String, arguments: [String], environment: [String: String]
  ) async throws -> Int32 {
    try await host.runProgram(
      executable, arguments: arguments, environment: environment, in: workingFolder)
  }

  func startProgram(_ executable: String, arguments: [String], environment: [String: String])
    async throws -> CoreStartedProgram
  {
    try await host.startProgram(
      executable, arguments: arguments, environment: environment, in: workingFolder)
  }

  func startProgram(
    _ executable: String, arguments: [String], environment: [String: String],
    options: CoreProgramOptions
  ) async throws -> CoreStartedProgram {
    try await host.startProgram(
      executable, arguments: arguments, environment: environment, in: workingFolder,
      options: options)
  }

  func log(_ line: String) {
    host.log(line)
  }

  var environment: [String: String] { host.environment }

  func waiting(for text: String?) async {
    guard phase == .launch else { return }
    await host.waiting(for: text)
  }

  func atLaunchEnd(_ key: String, _ body: @escaping @Sendable () async -> Void) async {
    guard phase == .launch else { return }
    await host.atLaunchEnd(key, body)
  }

  var windowHost: (any LaunchWindowHost)? { phase == .launch ? host.windowHost : nil }

  /// Where its programs start: the tree, or for a download, which has none, the host's
  /// own folder (its `temp`).
  private var workingFolder: URL {
    (try? tree()) ?? FileManager.default.temporaryDirectory
  }

  private func grantedItems(_ need: String) -> [JSONValue] {
    grantedNeeds[need]?.arrayValue ?? []
  }

  /// A path as the kernel sees it: links resolved, `/var` as `/private/var`.
  private static func real(_ url: URL) -> String {
    Access.realPathText(url)
  }
}
