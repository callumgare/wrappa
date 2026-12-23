import Darwin
import Foundation
import WineKit
import WrappaExtensionKit
import os

// `START wineserver`: Wine's session at build, and its stop
// (docs/modules/wine/running-programs.md § "Sharing a Wine server").
extension WineRunner {
  /// docs/modules/wine/running-programs.md § "Sharing a Wine server" - START wineserver: leftovers cleared,
  /// kept in the foreground, ready once its socket is there.
  static func startServer(
    _ command: WineCommand, _ wine: WineAtBuild, _ step: any StepContext,
    open: () async throws -> Void, close: @escaping @Sendable () async throws -> Void,
    launch: LaunchServer? = nil
  ) async throws {
    try await wine.server.clearLeftovers()
    // docs/modules/wine/drives-and-links.md § "The module's own links" - the server's session, closed at
    // its stop, or once its program has ended by itself and Wine's processes are gone.
    try await open()
    let output = FileManager.default.temporaryDirectory.appending(
      path: "wrappa-wineserver-output-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: output) }
    let program: any RunningWineProgram
    do {
      program = try await wine.runner.start(
        WineProgramLaunch(
          executable: command.program, arguments: inForeground(command.arguments),
          environment: wine.environment, output: output))
    } catch {
      try? await close()
      throw error
    }
    let started = StartedServer(installation: wine.installation, close: close, launch: launch)
    Self.serverSessions.withLock { $0[program.processIdentifier] = started }
    defer { _ = Self.serverSessions.withLock { $0.removeValue(forKey: program.processIdentifier) } }
    try await step.started(
      command.program.path(percentEncoded: false), pid: program.processIdentifier)
    let socket = WineAtBuild.serverSocket(for: wine.installation.prefix)
    while program.exitStatus == nil, !Task.isCancelled {
      if let socket, FileManager.default.fileExists(atPath: socket.path(percentEncoded: false)) {
        try await step.ready()
        break
      }
      try? await Task.sleep(for: .milliseconds(50))
    }
    let status = await program.wait(until: .distantFuture) ?? -1
    try Task.checkCancellation()
    // Ended, by its stop or by itself: once Wine's processes are gone, its session closes
    // (closing waits for them), whichever of this and the stop comes first. One that
    // can't close yet is left to the stop, which closes it once Wine is shut down.
    if !Task.isCancelled {
      do { try await close() } catch { wine.log("Wine's session isn't closed yet: \(error)") }
    }
    if status != 0 {
      throw step.refuse("wineserver exited \(status)" + Self.lastLines(output))
    }
  }

  /// The server's arguments, `--foreground` first unless they keep it in the foreground
  /// already (`--foreground`, `-f`, or `f` among short options run together), so the
  /// process started is the server, never one that forks it away
  /// (docs/modules/wine/running-programs.md § "Sharing a Wine server" - the runner adds --foreground).
  static func inForeground(_ arguments: [String]) -> [String] {
    let foreground = arguments.contains { argument in
      if argument == "--foreground" { return true }
      guard argument.hasPrefix("-"), !argument.hasPrefix("--") else { return false }
      // Short options run together, up to one that takes a value (`-k`, `-p`, `-d`).
      for letter in argument.dropFirst() {
        if letter == "f" { return true }
        if "kpd".contains(letter) { return false }
      }
      return false
    }
    return foreground ? arguments : ["--foreground"] + arguments
  }

  /// Stops a started server: Wine shut down beginning at its `wineserver -k`, as its
  /// programs are the session's (docs/modules/wine/running-programs.md § "Sharing a Wine server"). A pid
  /// that's no longer a `wineserver` is never signalled: gone, it's stopped; anything
  /// else is refused, and wrappa ends its own process itself.
  func stop(_ input: JSONValue, pid: Int32) async throws {
    guard let path = Self.serverProgram(of: pid) else {
      if kill(pid, 0) != 0 && errno == ESRCH {
        // Gone already: its session closed, when its start is known here.
        if let started = Self.serverSessions.withLock({ $0[pid] }) {
          try await started.close()
        }
        return
      }
      throw Refusal(
        "process \(pid) isn't the wineserver the runner started, so it isn't signalled")
    }
    let started = Self.serverSessions.withLock { $0[pid] }
    // <Contents>/SharedSupport/wine/bin/wineserver
    let contents = URL(fileURLWithPath: path).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let installation =
      started?.installation ?? WineTree.installation(contents, version: WineVersion(id: ""))
    let server = WineServer(
      installation: installation, runner: PlainWineProgramRunner(),
      environment: WineEnvironment.make(for: installation))
    _ = try await server.shutDown(fromKill: true)
    while Self.serverProgram(of: pid) == path { try await Task.sleep(for: .milliseconds(50)) }
    if let started {
      try await started.close()
    } else {
      try await BuildSession(installation: installation).close()
    }
  }

  /// Each started server's Wine and how its session closes, by its pid, while its start
  /// runs: so a stop that finds the server gone closes its session.
  static let serverSessions = OSAllocatedUnfairLock<[Int32: StartedServer]>(initialState: [:])

  /// The path of the `bin/wineserver` a process runs: its executable, or, for a script
  /// run by its interpreter, the argument naming it; nil if it runs neither, or is gone.
  static func serverProgram(of pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    let executable =
      length > 0
      ? String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
      : nil
    return ([executable].compactMap { $0 } + arguments(of: pid)).first {
      $0.hasSuffix("/bin/wineserver")
    }
  }

  /// A process's arguments, from `KERN_PROCARGS2`: `argc`, the executable's path,
  /// padding, then each argument ending in a 0; empty if they can't be read.
  static func arguments(of pid: pid_t) -> [String] {
    var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
    let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    var strings = bytes[4..<size].split(separator: 0, omittingEmptySubsequences: true)
      .map { String(decoding: $0, as: UTF8.self) }
    guard !strings.isEmpty else { return [] }
    strings.removeFirst()  // the executable's path
    return Array(strings.prefix(count))
  }
}

/// A server the runner started: its Wine, and how its session closes (at build its own
/// session's close, at launch letting go of the launch's).
struct StartedServer: Sendable {
  let installation: WineInstallation
  let close: @Sendable () async throws -> Void
  let launch: LaunchServer?
}
