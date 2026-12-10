import CWrappaSystem
import Foundation
import WrappaExtensionKit

/// What finds a sandboxed step's processes, wherever they've gone: its profile denies
/// reading a marker file of its own and allows a control file beside it, so a process
/// denied the one and allowed the other is the step's, whatever it did to leave its
/// session (docs/wrappfile/processes-and-mounts.md § "A `RUN`'s processes" - in a build,
/// wrappa finds all of it; how, from a spike:
/// docs/implementation-notes.md § "Risks the spec review found").
///
/// Both files must exist: a missing marker reads as denied for every process, and
/// without the control every App Sandboxed app on the Mac would match. So they're kept in
/// a folder the step can't write, and a check that finds wrappa's own process (which no
/// sandbox holds) finds nothing at all.
package final class Container: Sendable {
  package let folder: URL
  package let marker: URL
  package let control: URL

  /// How long what a command left is given to end by itself, and how long a stopped
  /// process is given to end before it's killed: ten seconds each
  /// (docs/wrappfile/processes-and-mounts.md § "A `RUN`'s processes").
  package static let grace: Double = 10
  /// Processes in the sandbox handed to another, which it leaves alone
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  private let spared = Locked<Set<pid_t>>([])

  /// Leaves processes alone from now on: they belong to a started process.
  package func spare(_ pids: [pid_t]) {
    spared.update { $0.formUnion(pids) }
  }

  /// Makes the marker and control files, in a folder of their own.
  package init(folder: URL) throws {
    self.folder = folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    marker = folder.appending(path: "marker")
    control = folder.appending(path: "control")
    for file in [marker, control] {
      guard FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
      else { throw ContainerError(message: "can't make \(file.path(percentEncoded: false))") }
    }
  }

  /// The rules a step's profile ends with: the marker denied, the control allowed. They
  /// come last, so no allowed folder lets the marker back in.
  package var profileRules: String {
    let marker = SandboxProfile.quoted(Self.real(marker))
    let control = SandboxProfile.quoted(Self.real(control))
    return """
      (allow file-read* (literal \(control)))
      (deny file-read* (literal \(marker)))

      """
  }

  /// The processes alive in the step's sandbox: every process on the Mac checked once.
  package func members() -> [pid_t] {
    let marker = Self.real(marker)
    let control = Self.real(control)
    // Both files there, and wrappa's own process (never sandboxed) not matching, or
    // nothing is trusted to be the step's.
    let manager = FileManager.default
    guard manager.fileExists(atPath: marker), manager.fileExists(atPath: control),
      !Self.isMember(getpid(), marker: marker, control: control)
    else { return [] }
    let me = getpid()
    let spared = spared.get()
    return Self.allProcesses().filter {
      $0 > 1 && $0 != me && !spared.contains($0)
        && Self.isMember($0, marker: marker, control: control)
    }
  }

  /// Sends a signal to every process in the sandbox.
  package func signal(_ signal: Int32) {
    for pid in members() { Darwin.kill(pid, signal) }
  }

  /// Waits up to the grace for what's in the sandbox to end by itself, then stops what's
  /// left; cancelling cuts the wait short and stops it at once. Returns what couldn't be
  /// ended.
  package func settle() async -> [pid_t] {
    let deadline = Date().addingTimeInterval(Self.grace)
    while Date() < deadline && !Task.isCancelled {
      if members().isEmpty { return [] }
      await pause(0.2)
    }
    return await stop()
  }

  /// Stops what's in the sandbox: `SIGTERM`, then `SIGKILL` of what's left after the
  /// grace, as `STOP` does (docs/wrappfile/instructions.md § "STOP"). Returns what
  /// couldn't be ended.
  package func stop() async -> [pid_t] {
    guard !members().isEmpty else { return [] }
    signal(SIGTERM)
    let deadline = Date().addingTimeInterval(Self.grace)
    while Date() < deadline {
      if members().isEmpty { return [] }
      await pause(0.2)
    }
    return await kill()
  }

  /// Kills what's in the sandbox, so none of it can start another process meanwhile:
  /// each is stopped (`SIGSTOP`) until a check finds none it hadn't, then all are sent
  /// `SIGKILL`, then `SIGCONT`, for the kernel to finish them. Returns what's still alive
  /// a few seconds later: one stuck in the kernel, which no signal ends.
  package func kill() async -> [pid_t] {
    var stopped: Set<pid_t> = []
    for _ in 0..<50 {
      let found = Set(members()).subtracting(stopped)
      if found.isEmpty { break }
      for pid in found { Darwin.kill(pid, SIGSTOP) }
      stopped.formUnion(found)
    }
    let end = Date().addingTimeInterval(5)
    repeat {
      let members = Set(members()).union(stopped)
      for pid in members { Darwin.kill(pid, SIGKILL) }
      for pid in members { Darwin.kill(pid, SIGCONT) }
      stopped = []
      await pause(0.1)
    } while !members().isEmpty && Date() < end
    return members()
  }

  /// A warning naming what couldn't be ended, by pid and program.
  package static func leftMessage(_ pids: [pid_t], of what: String) -> String {
    let named = pids.map { pid in
      var buffer = [CChar](repeating: 0, count: 4096)
      let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
      return length > 0 ? "\(pid) (\(String(cString: buffer)))" : "\(pid)"
    }
    return "\(what) left \(pids.count == 1 ? "a process" : "\(pids.count) processes") "
      + "that couldn't be ended, still running: \(named.joined(separator: ", "))"
  }

  /// Removes the marker and control, once nothing in the sandbox is left.
  package func remove() {
    try? FileManager.default.removeItem(at: folder)
  }

  private static func isMember(_ pid: pid_t, marker: String, control: String) -> Bool {
    wrappa_sandbox_check_path(pid, "file-read-data", marker) == 1
      && wrappa_sandbox_check_path(pid, "file-read-data", control) == 0
  }

  private static func allProcesses() -> [pid_t] {
    var count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    // Room for processes started since it was counted.
    count += 64
    var pids = [pid_t](repeating: 0, count: Int(count))
    let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    guard found > 0 else { return [] }
    return Array(pids.prefix(Int(found)))
  }

  private static func real(_ url: URL) -> String {
    Access.realPath(url).path(percentEncoded: false)
  }
}

struct ContainerError: Error, CustomStringConvertible {
  var message: String
  var description: String { message }
}

/// Waits without being cut short by cancelling: stopping what a cancelled build started
/// takes its full grace.
package func pause(_ seconds: Double) async {
  await withCheckedContinuation { continuation in
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { continuation.resume() }
  }
}
