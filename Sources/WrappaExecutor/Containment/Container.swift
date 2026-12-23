import CWrappaSystem
import Foundation
import WrappaExtensionKit

/// What finds a sandboxed step's processes, wherever they've gone: its profile denies
/// reading a marker file of its own and allows a control file beside it, so a process
/// denied the one and allowed the other is the step's, whatever it did to leave its
/// session (docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes" - in a build,
/// wrappa finds all of it; how, from a spike:
/// docs/internals/sandbox-and-processes.md § "Containing a step's processes").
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
  /// (docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"). A test that tells a
  /// wait cut short from one that took the grace lengthens it, so a loaded Mac's slowness
  /// can't be mistaken for either.
  @TaskLocal package static var grace: Double = 10

  /// Processes in the sandbox handed to started processes, with what they start, which
  /// its own clean-up leaves alone, and each started process ends
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  private let handing: Handing
  /// Who still needs the marker and control files: its step, and each started process
  /// handed some of it.
  private let holders = Locked(1)

  /// Hands processes in the sandbox to the started process `key` names: from now on they,
  /// and what they start, are its. Returns those of `pids` that aren't in it, none of
  /// which are handed. Each is read once, and checked to be in the sandbox, so what's
  /// handed is the process that was checked
  /// (docs/internals/sandbox-and-processes.md § "Programs a handler names").
  package func handOver(_ pids: [pid_t], to key: ObjectIdentifier) -> [pid_t] {
    let (marker, control) = (Self.real(marker), Self.real(control))
    let named = pids.map { pid in
      (pid, Handing.relations(of: pid) { Self.isMember($0, marker: marker, control: control) })
    }
    let refused = named.filter { $0.1 == nil }.map(\.0)
    guard refused.isEmpty else { return refused }
    let handed = named.compactMap(\.1)
    let rest = rawMembers().filter { !pids.contains($0) }.compactMap(ProcessRelations.init)
    return handing.handOver(pids, to: key, among: handed + rest)
  }

  /// A started process's share of what's handed over, by the key it was handed with.
  package func share(for key: ObjectIdentifier) -> HandedShare {
    HandedShare(key: key, owner: self)
  }

  /// A process in the sandbox, read once and checked to be there.
  package func member(_ pid: pid_t) -> ProcessRelations? {
    let (marker, control) = (Self.real(marker), Self.real(control))
    return Handing.relations(of: pid) { Self.isMember($0, marker: marker, control: control) }
  }

  /// Its step is over: from now on, whatever's in the sandbox is the started processes'
  /// it was handed to; nothing is its own.
  package func seal() {
    handing.seal()
  }

  /// Whether some of it was handed to a started process.
  package var hasHandedOver: Bool { handing.hasHandedOver }

  /// Another holds the marker and control files until it calls `release()`.
  package func retain() {
    holders.update { $0 += 1 }
  }

  /// Its holder is done with it: the files are removed once every holder is.
  package func release() {
    var last = false
    holders.update {
      $0 -= 1
      last = $0 <= 0
    }
    if last {
      handing.stopTracking()
      remove()
    }
  }

  /// Everything handed over alive now, to any started process: what its step's handler
  /// is spared when it's ended.
  package func handedMembers() -> [pid_t] {
    handing.allHanded()
  }

  /// Makes the marker and control files, in a folder of their own.
  package convenience init(folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    self.init(files: folder)
    for file in [marker, control] {
      guard FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
      else { throw ContainerError(message: "can't make \(file.path(percentEncoded: false))") }
    }
  }

  /// The container whose marker and control files are already in `folder`, made by a
  /// process that may have ended: nil when either is missing, as then nothing can be
  /// told to be in it. Nothing is handed over in it.
  package convenience init?(existing folder: URL) {
    self.init(files: folder)
    let manager = FileManager.default
    guard manager.fileExists(atPath: marker.path(percentEncoded: false)),
      manager.fileExists(atPath: control.path(percentEncoded: false))
    else { return nil }
  }

  private init(files folder: URL) {
    self.folder = folder
    let (marker, control) = (folder.appending(path: "marker"), folder.appending(path: "control"))
    (self.marker, self.control) = (marker, control)
    handing = Handing { _ in Self.rawMembers(marker: marker, control: control) }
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
    handing.own()
  }

  /// Every process alive in the step's sandbox, those handed over too.
  private func rawMembers() -> [pid_t] {
    Self.rawMembers(marker: marker, control: control)
  }

  private static func rawMembers(marker: URL, control: URL) -> [pid_t] {
    let marker = real(marker)
    let control = real(control)
    // Both files there, and wrappa's own process (never sandboxed) not matching, or
    // nothing is trusted to be the step's.
    let manager = FileManager.default
    guard manager.fileExists(atPath: marker), manager.fileExists(atPath: control),
      !isMember(getpid(), marker: marker, control: control)
    else { return [] }
    let me = getpid()
    // A look lists every process, then checks each: one that forks and exits between the
    // two (a daemon's double fork) leaves a child the list missed. So a look in which a
    // process listed was gone when checked is taken again, until one isn't.
    var found: [pid_t] = []
    for _ in 0..<20 {
      var vanished = false
      found = allProcesses().filter { pid in
        guard pid > 1 && pid != me else { return false }
        switch membership(pid, marker: marker, control: control) {
        case .member: return true
        case .other: return false
        case .gone:
          vanished = true
          return false
        }
      }
      if !vanished { break }
    }
    return found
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
  /// grace, as `STOP` does (docs/wrapp/instructions/stop.md § "STOP"). Returns what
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

  /// Kills what's in the sandbox, but what's handed over, so none of it can start another
  /// process meanwhile.
  package func kill() async -> [pid_t] {
    await kill { self.members() }
  }

  /// Kills `members()`, so none of it can start another process meanwhile:
  /// each is stopped (`SIGSTOP`) until a check finds none it hadn't, then all are sent
  /// `SIGKILL`, then `SIGCONT`, for the kernel to finish them. Returns what's still alive
  /// a few seconds later: one stuck in the kernel, which no signal ends.
  private func kill(_ members: @escaping @Sendable () -> [pid_t]) async -> [pid_t] {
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
      guard length > 0 else { return "\(pid)" }
      let path = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
      return "\(pid) (\(String(decoding: path, as: UTF8.self)))"
    }
    return "\(what) left \(pids.count == 1 ? "a process" : "\(pids.count) processes") "
      + "that couldn't be ended, still running: \(named.joined(separator: ", "))"
  }

  /// Removes the marker and control, once nothing in the sandbox is left.
  package func remove() {
    try? FileManager.default.removeItem(at: folder)
  }

  /// Whether `pid` is denied the marker and allowed the control, with both still there
  /// once checked. The folder is removed as its step ends, maybe while a late `SIGKILL`
  /// is looking for members, and once the marker is gone every process reads as denied
  /// it, unsandboxed ones too: a match is trusted only if the marker outlived it. Its
  /// folder's name is its own, so a marker once gone never comes back.
  private static func isMember(_ pid: pid_t, marker: String, control: String) -> Bool {
    membership(pid, marker: marker, control: control) == .member
  }

  private enum Membership { case member, other, gone }

  /// Whether `pid` is a member, as `isMember` tells, or was gone when checked.
  private static func membership(_ pid: pid_t, marker: String, control: String) -> Membership {
    let denied = wrappa_sandbox_check_path(pid, "file-read-data", marker)
    if denied == -1 && Darwin.kill(pid, 0) == -1 && errno == ESRCH { return .gone }
    guard denied == 1 && wrappa_sandbox_check_path(pid, "file-read-data", control) == 0
    else { return .other }
    let manager = FileManager.default
    return manager.fileExists(atPath: marker) && manager.fileExists(atPath: control)
      ? .member : .other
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

extension Container: HandingOwner {
  package func handedMembers(to key: ObjectIdentifier) -> [pid_t] { handing.handed(to: key) }
  package func killHanded(to key: ObjectIdentifier) async -> [pid_t] {
    await kill { self.handing.handed(to: key) }
  }
  package func retainHanded() { retain() }
  package func releaseHanded() { release() }
}

struct ContainerError: Error, CustomStringConvertible {
  var message: String
  var description: String { message }
}

/// Waits without being cut short by cancelling: stopping what a cancelled build started
/// takes its full grace.
package func pause(_ seconds: Double) async {
  await withCheckedContinuation { continuation in
    timerQueue.asyncAfter(deadline: .now() + seconds) { continuation.resume() }
  }
}
