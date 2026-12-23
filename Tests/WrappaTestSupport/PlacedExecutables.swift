import Darwin
import Foundation
import Synchronization

// Built executables a test runs from a path of its own (the test handler as a case's
// `bin/patcher`, the launcher in an app's `Contents/MacOS`), placed as hard links to a
// copy of the build's file this test process made, and never deleted while the test
// process runs (docs/testing.md § "Hard-linked executables").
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
// its path, until the test process has ended; the next test process removes them.
//
// Why a copy for each file name: macOS makes that path from the vnode's folder and its
// name, and can read them from two links as another is made or run: `a/bin/fonts` and
// `b/bin/hosts` give `a/bin/hosts`, which never existed, and the process is killed as above.
// With one name for every link to a file, the copy included, each such path is a link's.
//
// Why a copy of this process's own: the links an ended test process kept are deleted
// while this one runs, so they must not be links to a file anything still runs. Linked
// to the build's own file, they would be: a test running `.build/debug/…` directly, or
// another test process, starts a process named by an old link just as it's deleted.
// Linked to a copy only the process that made it links to, an ended process's links are
// to a file nothing runs any more.

/// Puts a built executable at `target` as a hard link to this test process's copy of it
/// under that name (made the first time), or a copy where a link can't be made (another volume). Only for
/// a file nothing changes in place, and that doesn't change while the tests run: a later
/// change to `source` isn't seen. Remove a folder holding one with
/// ``FixtureTree/remove(_:)``, never `FileManager.removeItem`, which deletes the link while
/// the test process runs (see the top of this file).
public func placeExecutable(_ source: URL, at target: URL) throws {
  PlacedExecutables.removeLeftByEndedProcesses()
  let copy = try PlacedExecutables.copy(of: source, named: target.lastPathComponent)
  do {
    try FileManager.default.linkItem(at: copy, to: target)
  } catch {
    try FileManager.default.copyItem(at: copy, to: target)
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
    /// This process's copy of each source placed, by the name it's placed under and the
    /// source's path.
    var copies: [[String]: URL] = [:]
    /// Those copies: every link to one is a placed link.
    var files: Set<FileID> = []
    /// Whether the links left by ended test processes have been removed yet.
    var swept = false
  }

  static let state = Mutex(State())

  /// Where each test process keeps its copies and lists the folders it kept placed links
  /// in: a folder named `<pid>-<start time>`.
  static var records: URL {
    // Shared by every test process, unlike their own folders.
    // swiftlint:disable:next tests_use_their_runs_folder
    FileManager.default.temporaryDirectory
      .appending(path: "wrappa-placed-executables", directoryHint: .isDirectory)
  }

  /// This process's folder there.
  static var own: URL {
    records.appending(
      path: "\(getpid())-\(startTime(of: getpid()) ?? 0)", directoryHint: .isDirectory)
  }

  /// This process's list of folders kept, a folder a line.
  static var record: URL { own.appending(path: "kept") }

  /// This process's copy of `source` for links named `name`, made the first time it's
  /// asked for.
  static func copy(of source: URL, named name: String) throws -> URL {
    let key = [name, realPath(source)]
    return try state.withLock { state in
      if let copy = state.copies[key] { return copy }
      let folder = own.appending(path: "copies/\(state.copies.count)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let copy = folder.appending(path: name)
      try FileManager.default.copyItem(at: source, to: copy)
      var info = stat()
      guard lstat(copy.path(percentEncoded: false), &info) == 0 else {
        throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: copy.path])
      }
      state.copies[key] = copy
      state.files.insert(FileID(info))
      return copy
    }
  }

  /// Whether `path` is a placed link to keep.
  static func isPlaced(_ info: stat) -> Bool {
    info.st_mode & S_IFMT == S_IFREG && state.withLock { $0.files.contains(FileID(info)) }
  }

  /// Notes a folder whose placed links were kept, for a later test process to remove.
  static func kept(_ root: URL) {
    let manager = FileManager.default
    try? manager.createDirectory(at: own, withIntermediateDirectories: true)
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
    // What those processes left running is stopped first, so none is started from a link
    // as it's deleted.
    _ = testTemporaryDirectory
    let first = state.withLock { state in
      defer { state.swept = true }
      return !state.swept
    }
    guard first else { return }
    removeLeft(in: records)
  }

  /// Removes what test processes that have ended left in `records`: the folders they kept
  /// placed links in, their copies and their own folders.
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
      let entry = records.appending(path: name)
      var isFolder: ObjCBool = false
      _ = manager.fileExists(atPath: entry.path(percentEncoded: false), isDirectory: &isFolder)
      let list = isFolder.boolValue ? entry.appending(path: "kept") : entry
      let folders = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
      for folder in folders.split(separator: "\n") {
        FixtureTree.removeAll(URL(fileURLWithPath: String(folder)))
      }
      FixtureTree.removeAll(entry)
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
