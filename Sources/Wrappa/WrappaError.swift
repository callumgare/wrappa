import Foundation
import WrappaRuntime

/// A failure (docs/swift-api.md § "Failing").
public struct WrappaError: Error, Sendable, CustomStringConvertible {
  /// What kind of failure it is.
  public var code: Code
  /// The failure summary the CLI prints.
  public var summary: String
  /// For `problems`: each problem, with its location.
  public var problems: [Problem]
  /// For `step-failed`: the statement (a step, or a `MOUNT`), its exit code and the last
  /// lines of its output.
  public var statement: BuildEvent.Statement?
  /// For `step-failed`: the step's exit status, when it ran a program that exited.
  public var exitCode: Int32?
  /// For `step-failed`: the last lines the step wrote.
  public var lastLines: [String]
  /// For `program-missing`, `link-out-of-app` and `special-file`: the path in the app.
  public var path: String?
  /// For `download-failed`: each URL tried, in order, and why it failed.
  public var failures: [DownloadFailure]
  /// For `lock-timed-out`: the lock, the stores using it, and its holder.
  public var lock: LockWaited?
  /// For `app-running`: its processes, each its executable's path and its process id.
  public var processes: [RunningProcess] = []
  /// For `destination-taken`: the bundle id of what's there, or nil when it has none.
  public var foundBundleID: String?
  /// For `no-space`: the volume, by its name.
  public var volume: String?
  /// Its summary as a handler is told it, when that's less: what it may not learn (a
  /// file's hash) left out. Nil when it's the summary.
  /// docs/extensions/extension-protocol.md § "`download`: getting a file"
  package var forHandler: String?

  /// A process running from inside an app.
  public struct RunningProcess: Sendable, Hashable {
    /// Its process id.
    public var pid: Int32
    /// Its executable's path.
    public var executable: String

    /// A process, by its id and its executable's path.
    public init(pid: Int32, executable: String) {
      self.pid = pid
      self.executable = executable
    }
  }

  /// One about a step the builder ran.
  init(
    code: Code, summary: String, step: BuildStep?, exitCode: Int32? = nil,
    lastLines: [String] = [], path: String? = nil, failures: [DownloadFailure] = [],
    lock: LockWaited? = nil
  ) {
    self.init(
      code: code, summary: summary, statement: step?.statement, exitCode: exitCode,
      lastLines: lastLines, path: path, failures: failures, lock: lock)
  }

  /// A failure, from its code, its summary and whichever of the other fields its code has.
  public init(
    code: Code, summary: String, problems: [Problem] = [],
    statement: BuildEvent.Statement? = nil,
    exitCode: Int32? = nil, lastLines: [String] = [], path: String? = nil,
    failures: [DownloadFailure] = [], lock: LockWaited? = nil
  ) {
    self.lock = lock
    self.code = code
    self.summary = summary
    self.problems = problems
    self.statement = statement
    self.exitCode = exitCode
    self.lastLines = lastLines
    self.path = path
    self.failures = failures
  }

  /// The summary as a handler may be told it.
  package var toldToHandler: String { forHandler ?? summary }

  /// One URL of a download that failed, and why.
  public struct DownloadFailure: Sendable, Hashable {
    /// The URL tried.
    public var url: String
    /// Why it failed there.
    public var reason: String

    /// A URL tried, and why it failed.
    public init(url: String, reason: String) {
      self.url = url
      self.reason = reason
    }
  }

  /// A lock a step waited for: its key and sharing, the names of the stores in the build
  /// that use it, and who held it, as its file records it.
  public struct LockWaited: Sendable, Hashable {
    /// The lock: its key and who shares it.
    public var lock: StoreLockKey
    /// The names of the build's stores that use it.
    public var stores: [String]
    /// Who held it, as its file records it; nil when it records no one.
    public var holder: LockHolder?

    /// A lock waited for, its stores and its holder.
    public init(lock: StoreLockKey, stores: [String], holder: LockHolder?) {
      self.lock = lock
      self.stores = stores
      self.holder = holder
    }
  }

  /// Its summary.
  public var description: String { summary }

  /// What kind of failure it is. A struct of static values, not an enum, so a new code
  /// doesn't break a caller's `switch`; each code's text is stable.
  public struct Code: Sendable, Hashable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    public var description: String { rawValue }

    /// `lint` or `plan` found errors in the `.wap` file, or in what it was given.
    public static let problems = Code(rawValue: "problems")
    /// A step failed.
    public static let stepFailed = Code(rawValue: "step-failed")
    /// A store's lock wasn't free within the lock wait.
    public static let lockTimedOut = Code(rawValue: "lock-timed-out")
    /// The program a `LAUNCH` or `APP --executable` names isn't in the app once built.
    public static let programMissing = Code(rawValue: "program-missing")
    /// A symlink in the app leads out of it, which signing would refuse.
    public static let linkOutOfApp = Code(rawValue: "link-out-of-app")
    /// A special file (a FIFO, a socket, a device) was left in a stage's tree.
    public static let specialFile = Code(rawValue: "special-file")
    /// Signing a file failed.
    public static let signingFailed = Code(rawValue: "signing-failed")
    /// The destination holds an app `replacing` refuses.
    public static let destinationTaken = Code(rawValue: "destination-taken")
    /// A download failed, or didn't match its checksum, at every URL it has.
    public static let downloadFailed = Code(rawValue: "download-failed")
    /// A program would have to run in a sandbox inside the caller's.
    public static let callerIsSandboxed = Code(rawValue: "caller-is-sandboxed")
    /// The app to replace is running.
    public static let appRunning = Code(rawValue: "app-running")
    /// The disk filled.
    public static let noSpace = Code(rawValue: "no-space")
  }

  static func problems(_ problems: [Problem]) -> WrappaError {
    WrappaError(
      code: .problems,
      summary: problems.map(\.description).joined(separator: "\n"), problems: problems)
  }
}
