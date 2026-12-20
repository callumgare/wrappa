import Darwin
import Foundation

// A test process keeps what it makes under a folder named for it, so a later one can tell
// what it left behind. wrappa starts a step's processes in sessions of their own and
// stops them itself, so when a test process dies partway (an interrupted `swift test`, a
// timeout that kills it), nothing ends what its builds and launches were running: they
// run on under launchd. One left polling a file kept the Mac's process listings (`ps`,
// and everything that lists processes) waiting up to 33 seconds at a time
// (docs/implementation-notes.md § "What a test run leaves running").

/// The folder this test process makes its temporary files and folders in:
/// `wrappa-test-run-<pid>-<start time>` in the Mac's temporary folder. Tests use it in
/// place of `FileManager.default.temporaryDirectory` (SwiftLint's
/// `tests_use_their_runs_folder`). The first use stops what test processes that have
/// ended left running.
public let testTemporaryDirectory: URL = TestRun.begin()

enum TestRun {
  static let prefix = "wrappa-test-run-"

  /// Stops what ended test processes left running, then makes this process's folder.
  static func begin() -> URL {
    let parent = FileManager.default.temporaryDirectory
    stopLeftovers(in: parent)
    let own = parent.appending(
      path: folderName(pid: getpid(), started: PlacedExecutables.startTime(of: getpid()) ?? 0),
      directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    return own
  }

  static func folderName(pid: pid_t, started: UInt64) -> String {
    "\(prefix)\(pid)-\(started)"
  }

  /// The folders in `parent` of test processes that have ended: a pid and start time no
  /// running process has. A test process running now, this one's or another checkout's,
  /// is never among them.
  static func endedRuns(in parent: URL) -> [URL] {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: parent.path(percentEncoded: false)))
      ?? []
    return names.compactMap { name in
      guard name.hasPrefix(prefix) else { return nil }
      let parts = name.dropFirst(prefix.count).split(separator: "-")
      guard parts.count == 2, let pid = pid_t(parts[0]), let started = UInt64(parts[1]),
        PlacedExecutables.startTime(of: pid) != started
      else { return nil }
      return parent.appending(path: name, directoryHint: .isDirectory)
    }
  }

  /// Kills the processes ended test processes left running: each of this account's whose
  /// program, working folder or an argument is in one of their folders. Each is stopped
  /// first, so none can start another as they're killed.
  ///
  /// - Returns: those it found.
  @discardableResult static func stopLeftovers(in parent: URL) -> [pid_t] {
    let ended = endedRuns(in: parent)
    guard !ended.isEmpty else { return [] }
    let found = accountProcesses { process in ended.contains { process.isIn($0) } }
    // Named before they're killed, so a test that leaves one can be found.
    let names = found.map { pid in "\(pid) \((arguments(of: pid) ?? []).joined(separator: " "))" }
    for pid in found { kill(pid, SIGSTOP) }
    for pid in found { kill(pid, SIGKILL) }
    if !found.isEmpty {
      FileHandle.standardError.write(
        Data(
          ("wrappa tests: killed \(found.count) processes that ended test runs left running:\n"
            + names.map { "  \($0)\n" }.joined()).utf8))
    }
    return found
  }
}

/// What the sweep reads of a process: its program, working folder and arguments.
struct ProcessPlaces {
  var program: String?
  var workingFolder: String?
  var arguments: [String]

  /// Whether any of them is `folder` or in it, written with or without `/private`.
  func isIn(_ folder: URL) -> Bool {
    let path = folder.path(percentEncoded: false).trimmingSuffix("/")
    let forms =
      path.hasPrefix("/private/")
      ? [path, String(path.dropFirst("/private".count))] : [path, "/private" + path]
    let texts = [program, workingFolder].compactMap(\.self) + arguments
    return texts.contains { text in
      forms.contains { text == $0 || text.contains($0 + "/") || text.hasSuffix($0) }
    }
  }
}

/// This account's processes, other than this one, whose places `matches` accepts, read
/// in-process from the kernel.
func accountProcesses(where matches: (ProcessPlaces) -> Bool) -> [pid_t] {
  let me = getpid()
  let uid = getuid()
  return allPIDs().filter { pid in
    guard pid > 0, pid != me, owner(of: pid) == uid else { return false }
    let places = ProcessPlaces(
      program: program(of: pid), workingFolder: workingFolder(of: pid),
      arguments: arguments(of: pid) ?? [])
    return matches(places)
  }
}

/// Every process's id.
func allPIDs() -> [pid_t] {
  let count = proc_listallpids(nil, 0)
  guard count > 0 else { return [] }
  // Room for processes started since it was counted.
  var pids = [pid_t](repeating: 0, count: Int(count) + 64)
  let found = pids.withUnsafeMutableBytes {
    proc_listallpids($0.baseAddress, Int32($0.count))
  }
  return found > 0 ? Array(pids.prefix(Int(found))) : []
}

private func owner(of pid: pid_t) -> uid_t? {
  var info = proc_bsdshortinfo()
  let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
  guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
  return info.pbsi_uid
}

private func program(of pid: pid_t) -> String? {
  var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
  let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
  guard length > 0 else { return nil }
  return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
}

private func workingFolder(of pid: pid_t) -> String? {
  var info = proc_vnodepathinfo()
  let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
  guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
  return withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
    String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
  }
}

extension String {
  fileprivate func trimmingSuffix(_ suffix: String) -> String {
    hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
  }
}
