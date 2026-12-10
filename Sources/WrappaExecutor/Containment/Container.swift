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

  /// Processes in the sandbox handed to a started process, with what they start, which
  /// its own clean-up leaves alone, and the started process ends
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  private struct Handed {
    var lineage = Lineage()
    /// Its step is over: whatever's left in the sandbox is the started process's.
    var sealed = false
    /// Who still needs the marker and control files: its step, and each started process
    /// handed some of it.
    var holders = 1
    var tracking: Task<Void, Never>?
  }
  private let handed = Locked(Handed())

  /// Hands processes in the sandbox to a started process: from now on they, and what
  /// they start, aren't its own. Returns those of `pids` that aren't in it, none of which
  /// are handed.
  package func handOver(_ pids: [pid_t]) -> [pid_t] {
    let members = rawMembers().compactMap(ProcessRelations.init)
    var refused: [pid_t] = []
    handed.update {
      refused = $0.lineage.add(pids, among: members)
      // What's handed is looked at often while its step runs, so a child it starts is
      // found before its parent ends and it's reparented.
      if $0.tracking == nil && !$0.lineage.isEmpty {
        $0.tracking = Task { [weak self] in
          while !Task.isCancelled {
            await pause(0.25)
            guard let self else { return }
            _ = self.split()
          }
        }
      }
    }
    return refused
  }

  /// Its step is over: from now on, whatever's in the sandbox is the started process's
  /// it was handed to; nothing is its own.
  package func seal() {
    handed.update {
      $0.sealed = true
      $0.tracking?.cancel()
      $0.tracking = nil
    }
  }

  /// Whether some of it was handed to a started process.
  package var hasHandedOver: Bool { !handed.get().lineage.isEmpty }

  /// Another holds the marker and control files until it calls `release()`.
  package func retain() {
    handed.update { $0.holders += 1 }
  }

  /// Its holder is done with it: the files are removed once every holder is.
  package func release() {
    var last = false
    handed.update {
      $0.holders -= 1
      last = $0.holders <= 0
      if last {
        $0.tracking?.cancel()
        $0.tracking = nil
      }
    }
    if last { remove() }
  }

  /// The processes alive in the sandbox, split into those handed over and its own.
  private func split() -> (handed: [pid_t], own: [pid_t]) {
    let all = rawMembers()
    let state = handed.get()
    if state.sealed { return (all, []) }
    if state.lineage.isEmpty { return ([], all) }
    let members = all.compactMap(ProcessRelations.init)
    var found: (handed: [pid_t], own: [pid_t]) = ([], [])
    handed.update { found = $0.lineage.split(members) }
    return found
  }

  /// The processes handed over alive now, with what they started: once its step is
  /// over, all of the sandbox's.
  package func handedMembers() -> [pid_t] {
    hasHandedOver ? split().handed : []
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

  /// The processes alive in the step's sandbox, but those handed to a started process:
  /// every process on the Mac checked once.
  package func members() -> [pid_t] {
    split().own
  }

  /// Every process alive in the step's sandbox, those handed over too.
  private func rawMembers() -> [pid_t] {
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

  /// Sends a signal to every process in the sandbox, but those handed over.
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

  /// Kills what's in the sandbox (but what's handed over; or, `handed`, only that), so
  /// none of it can start another process meanwhile:
  /// each is stopped (`SIGSTOP`) until a check finds none it hadn't, then all are sent
  /// `SIGKILL`, then `SIGCONT`, for the kernel to finish them. Returns what's still alive
  /// a few seconds later: one stuck in the kernel, which no signal ends.
  package func kill(handed: Bool = false) async -> [pid_t] {
    let members = { handed ? self.handedMembers() : self.members() }
    var stopped: Set<pid_t> = []
    for _ in 0..<50 {
      let found = Set(members()).subtracting(stopped)
      if found.isEmpty { break }
      for pid in found { Darwin.kill(pid, SIGSTOP) }
      stopped.formUnion(found)
    }
    let end = Date().addingTimeInterval(5)
    repeat {
      let found = Set(members()).union(stopped)
      for pid in found { Darwin.kill(pid, SIGKILL) }
      for pid in found { Darwin.kill(pid, SIGCONT) }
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

extension Container: HandedPrograms {
  package func retainHanded() { retain() }
  package func releaseHanded() { release() }
  package func killHanded() async -> [pid_t] { await kill(handed: true) }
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
