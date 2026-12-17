import Darwin
import Foundation
import Synchronization

// Built executables a test runs from a path of its own (the test handler as a case's
// `bin/patcher`, the launcher in an app's `Contents/MacOS`), placed as hard links to the
// build's file, and never deleted while the test process runs
// (docs/implementation-notes.md § "Hard-linked executables in tests").
//
// Why links: a program's first run from a new file waits while macOS checks it, a second
// or more for the launcher and far longer under load; a link is the file already
// checked.
//
// Why never deleted: every link is one vnode, and macOS names a process by the link that
// vnode was last run through, whichever case's that was. syspolicyd checks each new
// process by reading the file at that path; if that other case has just deleted its
// folder, the read fails and syspolicyd kills the process ("Terminating process due to
// Malware rejection"): a handler SIGKILLed before it answers `hello`, a launcher that
// never records `started`. So `FixtureTree.remove` keeps a placed link, and the folders on
// its path, until the test process has ended; the next test process removes them. A link
// left by an ended process is safe to delete: nothing runs through it any more, so no
// process is named by it.

/// Puts a built executable at `target` as a hard link to it, or a copy where a link can't
/// be made (another volume). Only for a file nothing changes in place: a write to the link
/// is a write to the build's own. Remove a folder holding one with ``FixtureTree/remove(_:)``,
/// never `FileManager.removeItem`, which deletes the link while the test process runs
/// (see the top of this file).
public func placeExecutable(_ source: URL, at target: URL) throws {
  PlacedExecutables.removeLeftByEndedProcesses()
  do {
    try FileManager.default.linkItem(at: source, to: target)
  } catch {
    try FileManager.default.copyItem(at: source, to: target)
    return
  }
  var info = stat()
  if lstat(target.path(percentEncoded: false), &info) == 0 {
    PlacedExecutables.state.withLock { _ = $0.files.insert(FileID(info)) }
  }
}

/// A file by its device and inode: every link to it is the same file.
struct FileID: Hashable {
  let device: dev_t
  let inode: ino_t

  init(_ info: stat) {
    device = info.st_dev
    inode = info.st_ino
  }
}

enum PlacedExecutables {
  struct State {
    /// The files placed by link in this process.
    var files: Set<FileID> = []
    /// Whether the links left by ended test processes have been removed yet.
    var swept = false
  }

  static let state = Mutex(State())

  /// Where each test process lists the folders it kept placed links in: a file named
  /// `<pid>-<start time>` a folder a line.
  static var records: URL {
    FileManager.default.temporaryDirectory
      .appending(path: "wrappa-placed-executables", directoryHint: .isDirectory)
  }

  /// This process's record.
  static var record: URL {
    records.appending(path: "\(getpid())-\(startTime(of: getpid()) ?? 0)")
  }

  /// Whether `path` is a placed link to keep.
  static func isPlaced(_ info: stat) -> Bool {
    info.st_mode & S_IFMT == S_IFREG && state.withLock { $0.files.contains(FileID(info)) }
  }

  /// Notes a folder whose placed links were kept, for a later test process to remove.
  static func kept(_ root: URL) {
    let manager = FileManager.default
    try? manager.createDirectory(at: records, withIntermediateDirectories: true)
    let line = Data((root.path(percentEncoded: false) + "\n").utf8)
    let path = record.path(percentEncoded: false)
    state.withLock { _ in
      if !manager.fileExists(atPath: path) { manager.createFile(atPath: path, contents: nil) }
      if let handle = FileHandle(forWritingAtPath: path) {
        handle.seekToEndOfFile()
        handle.write(line)
        try? handle.close()
      }
    }
  }

  /// Removes, once a process, the folders test processes that have ended kept placed
  /// links in (with what's left in them), and their records.
  static func removeLeftByEndedProcesses() {
    let first = state.withLock { state in
      defer { state.swept = true }
      return !state.swept
    }
    guard first else { return }
    removeLeft(in: records)
  }

  /// Removes the folders listed in `records` by test processes that have ended, and their
  /// records.
  static func removeLeft(in records: URL) {
    let manager = FileManager.default
    let names = (try? manager.contentsOfDirectory(atPath: records.path(percentEncoded: false)))
    for name in names ?? [] {
      let parts = name.split(separator: "-")
      guard parts.count == 2, let pid = pid_t(parts[0]), let started = UInt64(parts[1]) else {
        continue
      }
      // Still running: its links may still name its processes.
      if startTime(of: pid) == started { continue }
      let file = records.appending(path: name)
      let folders = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
      for folder in folders.split(separator: "\n") {
        FixtureTree.removeAll(URL(fileURLWithPath: String(folder)))
      }
      try? manager.removeItem(at: file)
    }
  }

  /// When a process started, in seconds since 1970, or nil when there's none with `pid`.
  static func startTime(of pid: pid_t) -> UInt64? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return info.pbi_start_tvsec
  }
}
