import Darwin
import Foundation

/// A Wine program to start: `wine`, `wineserver` or one of the version's own.
public struct WineProgramLaunch: Sendable, Equatable {
  /// The program to run.
  public var executable: URL
  /// Its arguments.
  public var arguments: [String]
  /// Its whole environment, as `WineEnvironment.make` gives it.
  public var environment: [String: String]
  /// The folder it starts in; nil leaves the runner's own.
  public var workingFolder: URL?
  /// A file its output and errors are added to; nil sends them nowhere.
  public var output: URL?

  /// A program to start, from its parts.
  public init(
    executable: URL, arguments: [String], environment: [String: String],
    workingFolder: URL? = nil, output: URL? = nil
  ) {
    self.executable = executable
    self.arguments = arguments
    self.environment = environment
    self.workingFolder = workingFolder
    self.output = output
  }
}

/// A Wine program started by a `WineProgramRunner`.
public protocol RunningWineProgram: AnyObject, Sendable {
  var processIdentifier: pid_t { get }
  /// Its exit status once it has ended; nil while it runs.
  var exitStatus: Int32? { get }
  /// Sends it a signal.
  func signal(_ signal: Int32)
}

/// How `WineKit` starts Wine's programs: it runs nothing itself without being told how,
/// so at build every one runs in the step's sandbox, started by wrappa's own code, which is
/// asynchronous, and at launch plainly
/// (`PlainWineProgramRunner`).
///
/// docs/implementation-notes.md § "Testing Wine" - `WineKit` runs nothing without being told how
public protocol WineProgramRunner: Sendable {
  func start(_ launch: WineProgramLaunch) async throws -> any RunningWineProgram
}

extension RunningWineProgram {
  /// Waits for it to end, until the deadline; its exit status, or nil if it was still
  /// running then. Cancelled, it ends the program and stops waiting: its status then, or
  /// nil, so the caller, seeing it's cancelled, goes no further.
  public func wait(until deadline: Date) async -> Int32? {
    while true {
      if let status = exitStatus { return status }
      if Task.isCancelled {
        await end()
        return exitStatus
      }
      if Date() >= deadline { return nil }
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  /// Ends it, `SIGTERM` then `SIGKILL` a second later, and waits for it, cancelled or not.
  public func end() async {
    guard exitStatus == nil else { return }
    signal(SIGTERM)
    if await waitRegardless(until: Date().addingTimeInterval(1)) == nil {
      signal(SIGKILL)
      _ = await waitRegardless(until: Date().addingTimeInterval(5))
    }
  }

  /// Waits for it to end, until the deadline, whether or not the task is cancelled, as
  /// ending it is done either way.
  private func waitRegardless(until deadline: Date) async -> Int32? {
    while true {
      if let status = exitStatus { return status }
      if Date() >= deadline { return nil }
      await pause(.milliseconds(50))
    }
  }
}

/// The queue a pause's timer fires on: a serial queue of its own is overcommit, so it's
/// given a thread even when every CPU is busy, where `DispatchQueue.global()`'s work can
/// wait far past its deadline.
private let pauseQueue = DispatchQueue(label: "winekit.pause", qos: .userInitiated)

/// A pause that a cancelled task still takes, so a loop that must finish doesn't spin.
func pause(_ duration: Duration) async {
  let nanoseconds =
    Int(duration.components.seconds) * 1_000_000_000
    + Int(duration.components.attoseconds / 1_000_000_000)
  await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
    pauseQueue.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) {
      done.resume()
    }
  }
}

extension WineProgramRunner {
  /// Runs a program to its end, or until the deadline, when it's ended; its exit status,
  /// or nil if it was ended.
  public func run(_ launch: WineProgramLaunch, timeout: TimeInterval) async throws -> Int32? {
    let program = try await start(launch)
    if let status = await program.wait(until: Date().addingTimeInterval(timeout)) {
      return status
    }
    await program.end()
    return nil
  }
}

/// Starts Wine's programs as plain processes: at launch, and in a caller's own launcher.
public struct PlainWineProgramRunner: WineProgramRunner {
  /// The runner; it has nothing to configure.
  public init() {}

  /// Starts the program as a `Process`, its output and errors added to `launch.output`.
  public func start(_ launch: WineProgramLaunch) throws -> any RunningWineProgram {
    let process = Process()
    process.executableURL = launch.executable
    process.arguments = launch.arguments
    process.environment = launch.environment
    if let folder = launch.workingFolder { process.currentDirectoryURL = folder }
    process.standardInput = FileHandle.nullDevice
    if let output = launch.output {
      let path = output.path(percentEncoded: false)
      if !FileManager.default.fileExists(atPath: path) {
        FileManager.default.createFile(atPath: path, contents: nil)
      }
      let handle = try FileHandle(forWritingTo: output)
      try handle.seekToEnd()
      process.standardOutput = handle
      process.standardError = handle
    } else {
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
    }
    try process.run()
    return PlainWineProgram(process)
  }
}

final class PlainWineProgram: RunningWineProgram, @unchecked Sendable {
  private let process: Process

  init(_ process: Process) { self.process = process }

  var processIdentifier: pid_t { process.processIdentifier }

  var exitStatus: Int32? { process.isRunning ? nil : process.terminationStatus }

  func signal(_ signal: Int32) {
    if process.isRunning { _ = kill(process.processIdentifier, signal) }
  }
}
