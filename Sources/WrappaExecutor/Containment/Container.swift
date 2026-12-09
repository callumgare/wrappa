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
    return Self.allProcesses().filter {
      $0 > 1 && $0 != me && Self.isMember($0, marker: marker, control: control)
    }
  }

  /// Sends a signal to every process in the sandbox.
  package func signal(_ signal: Int32) {
    for pid in members() { kill(pid, signal) }
  }

  /// Waits up to the grace for what's in the sandbox to end by itself, then stops what's
  /// left.
  package func settle() async {
    let deadline = Date().addingTimeInterval(Self.grace)
    while Date() < deadline {
      if members().isEmpty { return }
      await pause(0.2)
    }
    await stop()
  }

  /// Stops what's in the sandbox: `SIGTERM`, then `SIGKILL` of what's left after the
  /// grace, as `STOP` does (docs/wrappfile/instructions.md § "STOP").
  package func stop() async {
    guard !members().isEmpty else { return }
    signal(SIGTERM)
    let deadline = Date().addingTimeInterval(Self.grace)
    while Date() < deadline {
      if members().isEmpty { return }
      await pause(0.2)
    }
    let end = Date().addingTimeInterval(5)
    repeat {
      signal(SIGKILL)
      await pause(0.1)
    } while !members().isEmpty && Date() < end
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
