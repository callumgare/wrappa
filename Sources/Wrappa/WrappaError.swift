import Foundation
import WrappaExtensionKit
import WrappaRuntime
import WrappaSyntax

/// A failure (docs/swift-api.md § "Failing").
public struct WrappaError: Error, Sendable, CustomStringConvertible {
  /// What kind of failure it is.
  public var code: Code
  /// The failure summary the CLI prints.
  public var summary: String
  /// For `problems`: each problem, with its location.
  public var problems: [Problem]
  /// The id of the check it has, when it has one (docs/check-ids.md); most step failures
  /// have none.
  public var check: String?
  /// Where it happened, for a failure that happened somewhere: the run's id in the plan's
  /// run order (docs/swift-api.md § "Failing").
  public var run: Int?
  /// Where it happened: the id of the run's statement in the plan.
  public var statement: Int?
  /// Where it happened: where its statement is written.
  public var at: SourceLocation?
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
  /// docs/extensions/protocol/needs.md § "`download`: getting a file"
  package var forHandler: String?
  /// What went wrong, as the builder's events' `error` has it (`message`), when that's less
  /// than the summary: the step it happened in left out, as the error's place says where.
  /// Nil when it's the summary.
  /// docs/formats/events.md § "An error"
  package var message: String?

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

  /// One about a step the builder ran, placed where it is: its summary names the step, and
  /// its message, what went wrong there, doesn't.
  init(
    code: Code, step: BuildStep, failed: Any, exitCode: Int32? = nil,
    lastLines: [String] = [], path: String? = nil, failures: [DownloadFailure] = [],
    lock: LockWaited? = nil
  ) {
    self.init(
      code: code, summary: "\(step.label) failed: \(failed)", exitCode: exitCode,
      lastLines: lastLines, path: path, failures: failures, lock: lock)
    let reason = "\(failed)"
    message = reason.prefix(1).uppercased() + reason.dropFirst()
    place(step.place)
  }

  /// A failure, from its code, its summary and whichever of the other fields its code has.
  public init(
    code: Code, summary: String, problems: [Problem] = [], check: String? = nil,
    run: Int? = nil, statement: Int? = nil, at: SourceLocation? = nil,
    exitCode: Int32? = nil, lastLines: [String] = [], path: String? = nil,
    failures: [DownloadFailure] = [], lock: LockWaited? = nil
  ) {
    self.lock = lock
    self.code = code
    self.summary = summary
    self.problems = problems
    self.check = check
    self.run = run
    self.statement = statement
    self.at = at
    self.exitCode = exitCode
    self.lastLines = lastLines
    self.path = path
    self.failures = failures
  }

  /// Places it where it happened, when that's somewhere.
  mutating func place(_ place: ErrorPlace?) {
    guard let place else { return }
    run = place.run
    statement = place.statement
    at = place.at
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

/// Where a failure happened: its run, its statement, and where that's written
/// (docs/formats/events.md § "An error").
struct ErrorPlace: Sendable, Hashable {
  var run: Int?
  var statement: Int?
  var at: SourceLocation?
}

extension WrappaError {
  /// The error as the builder's events carry it, `error`: its code, check and message,
  /// where it happened, and what else it knows (docs/formats/events.md § "An error"). A field
  /// that doesn't apply is absent.
  public var json: JSONValue {
    var json: [String: JSONValue] = [
      "code": .string(code.rawValue), "message": .string(message ?? summary),
    ]
    if let check { json["check"] = .string(check) }
    if let run { json["run"] = .number(Double(run)) }
    if let statement { json["statement"] = .number(Double(statement)) }
    if let at { json["at"] = at.eventJSON }
    if !problems.isEmpty {
      json["problems"] = .array(
        problems.map { problem in
          var json: [String: JSONValue] = [
            "check": .string(problem.check), "severity": "error",
            "message": .string(problem.message),
          ]
          if let location = problem.location { json["at"] = location.eventJSON }
          return .object(json)
        })
    }
    if !failures.isEmpty {
      json["failures"] = .array(
        failures.map { ["url": .string($0.url), "reason": .string($0.reason)] })
    }
    if let exitCode { json["exit-code"] = .number(Double(exitCode)) }
    if !lastLines.isEmpty { json["last-lines"] = .array(lastLines.map(JSONValue.string)) }
    if let lock {
      json["lock"] = Builder.lockJSON(lock.lock, stores: lock.stores)
      if let holder = lock.holder { json["holder"] = Builder.holderJSON(holder) }
    }
    return .object(json)
  }
}
