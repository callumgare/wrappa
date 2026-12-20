import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// Putting a staged app in place (docs/swift-api.md § "Installing").
enum Installing {
  /// A destination as installing reads it: `.` and `..` taken out by its text, and
  /// without the slash a folder's URL ends with, so `Drift.app/` naming a symbolic link is the link, never
  /// what it leads to (`lstat` and `rename` follow a path's trailing slash).
  static func normalized(_ destination: URL) -> URL {
    URL(
      fileURLWithPath: HostPath.normalized(destination.path(percentEncoded: false)),
      isDirectory: false)
  }

  /// Fails unless `replacing` allows what's at the destination: nothing, an app with the
  /// same bundle id (`.sameBundleID`), or anything (`.anything`). Returns whether
  /// something is there. A destination that's a symbolic link is refused, never followed.
  /// docs/swift-api.md § "Describing a build" - checked before the first step, and again
  /// when the app is installed.
  @discardableResult
  static func check(
    _ destination: URL, replacing: BuildRequest.Destination.Replacing, appID: String
  ) throws -> Bool {
    let destination = normalized(destination)
    let path = destination.path(percentEncoded: false)
    var info = stat()
    guard lstat(path, &info) == 0 else { return false }
    if (info.st_mode & S_IFMT) == S_IFLNK {
      throw WrappaError(
        code: .destinationTaken,
        summary:
          "\(path) is a symbolic link: wrappa installs only where the app itself would be, never through a link"
      )
    }
    switch replacing {
    case .anything:
      return true
    case .never:
      throw WrappaError(
        code: .destinationTaken,
        summary:
          "\(path) is already there\(described(bundleID(of: destination))), and nothing may be replaced"
      )
    case .sameBundleID:
      let found = bundleID(of: destination)
      // Compared ignoring case, as LaunchServices compares bundle ids.
      if let found, found.lowercased() == appID.lowercased() { return true }
      var error = WrappaError(
        code: .destinationTaken,
        summary: found.map {
          "\(path) is an app with the bundle id \($0), not \(appID): give --force to replace it"
        }
          ?? "\(path) is already there, and isn't an app with a bundle id, so it can't be \(appID)'s: give --force to replace it"
      )
      error.foundBundleID = found
      throw error
    }
  }

  private static func described(_ id: String?) -> String {
    id.map { " (an app with the bundle id \($0))" } ?? ""
  }

  /// The bundle id of an app's folder, from its `Contents/Info.plist`; nil for anything
  /// that isn't a folder with one.
  static func bundleID(of app: URL) -> String? {
    let file = app.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: file),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    else { return nil }
    return plist["CFBundleIdentifier"] as? String
  }

  /// The person's processes running from inside an app's bundle: each whose executable
  /// is inside it (the app's own, and any it started from inside it), or whose first
  /// argument that isn't an option is a path inside it, as a script inside it is run
  /// (`/bin/sh …/Contents/MacOS/launch`, an `APP --executable` script). Another account's
  /// can't be seen without root (docs/swift-api.md § "Installing").
  static func processes(inside app: URL) -> [WrappaError.RunningProcess] {
    let path = normalized(app).path(percentEncoded: false)
    guard let real = realpath(path, nil) else { return [] }
    let root = String(cString: real)
    free(real)
    let prefix = root.hasSuffix("/") ? root : root + "/"
    // The path as given too, for a script started through a link to the app's folder.
    let prefixes = Set([prefix, path.hasSuffix("/") ? path : path + "/"])
    let inside = { (candidate: String) in prefixes.contains { candidate.hasPrefix($0) } }
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) * 2)
    let found = pids.withUnsafeMutableBytes {
      proc_listallpids($0.baseAddress, Int32($0.count))
    }
    guard found > 0 else { return [] }
    var running: [WrappaError.RunningProcess] = []
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    for pid in pids.prefix(Int(found)) where pid > 0 {
      let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
      guard length > 0 else { continue }
      let path = String(
        decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
      if path.hasPrefix(prefix) {
        running.append(.init(pid: pid, executable: path))
      } else if let script = scriptArgument(of: pid) {
        let resolved = realpath(script, nil).map { pointer in
          defer { free(pointer) }
          return String(cString: pointer)
        }
        if inside(script) || resolved.map({ $0.hasPrefix(prefix) }) == true {
          running.append(.init(pid: pid, executable: resolved ?? script))
        }
      }
    }
    return running.sorted { $0.pid < $1.pid }
  }

  /// A process's first argument after its program that isn't an option, when it's an
  /// absolute path, from `KERN_PROCARGS2`: the script an interpreter runs. Nil for
  /// another account's process, which can't be read.
  static func scriptArgument(of pid: pid_t) -> String? {
    guard let bytes = arguments(of: pid) else { return nil }
    let size = bytes.count
    // argc, then the executable's path, the NULs padding it, then argv's strings.
    let argc = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    var at = MemoryLayout<Int32>.size
    while at < size, bytes[at] != 0 { at += 1 }
    while at < size, bytes[at] == 0 { at += 1 }
    var arguments: [String] = []
    while at < size, arguments.count < argc {
      let start = at
      while at < size, bytes[at] != 0 { at += 1 }
      arguments.append(String(decoding: bytes[start..<at], as: UTF8.self))
      at += 1
    }
    guard let first = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }),
      first.hasPrefix("/")
    else { return nil }
    return first
  }

  /// A process's `KERN_PROCARGS2`: argc, its executable's path, then its arguments. Nil
  /// for another account's process, or one that has gone. While a process execs
  /// (`/bin/sh` does, starting the shell it stands for, as a script inside the app
  /// starts), macOS answers `EIO` for a moment, then `EINVAL`, as for a process that can't
  /// be read, and may give arguments not yet written: so each is asked again, for up to
  /// two seconds, rather than taken as a process that isn't the app's; `EINVAL` only for
  /// one of this account's that's alive.
  static func arguments(of pid: pid_t) -> [UInt8]? {
    var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    let deadline = Date().addingTimeInterval(2)
    while true {
      var size = 0
      if sysctl(&name, 3, nil, &size, nil, 0) == 0 {
        guard size > MemoryLayout<Int32>.size else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        if sysctl(&name, 3, &bytes, &size, nil, 0) == 0 {
          guard size > MemoryLayout<Int32>.size else { return nil }
          // Its executable's path comes first, never empty but while it execs, when what
          // follows argc can still be all NULs.
          if bytes[MemoryLayout<Int32>.size] != 0 { return Array(bytes.prefix(size)) }
          guard Date() < deadline else { return nil }
          usleep(1_000)
          continue
        }
      }
      let failure = errno
      // ENOMEM: its arguments grew between asking their size and reading them, as they
      // do when it execs meanwhile.
      guard
        failure == EIO || failure == ENOMEM || (failure == EINVAL && isOwnAndAlive(pid)),
        Date() < deadline
      else { return nil }
      usleep(1_000)
    }
  }

  /// Whether a process is this account's, and not a zombie (whose arguments are gone).
  private static func isOwnAndAlive(_ pid: pid_t) -> Bool {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
    // SZOMB, from sys/proc.h: ended, waiting to be reaped.
    return info.pbi_uid == getuid() && info.pbi_status != 5
  }

  /// Fails with `app-running` when a process runs from inside what's at the destination.
  static func checkNotRunning(_ destination: URL) throws {
    let running = processes(inside: destination)
    guard !running.isEmpty else { return }
    let named = running.map {
      "\(URL(fileURLWithPath: $0.executable).lastPathComponent) (\($0.pid), \($0.executable))"
    }
    var error = WrappaError(
      code: .appRunning,
      summary:
        "\(destination.path(percentEncoded: false)) is running, so it can't be replaced: quit it first. Its processes: \(named.joined(separator: ", "))"
    )
    error.processes = running
    throw error
  }

  /// Puts the app at `staged`, on the destination's volume, in place, returning whether
  /// something was replaced:
  ///
  /// - where nothing is there, a rename (`RENAME_EXCL`);
  /// - where something is, the two swapped in one step (`renamex_np`'s `RENAME_SWAP`),
  ///   the old app left at `staged`, to be removed with the staging folder;
  /// - on a volume that can't swap, `FileManager.replaceItemAt`, which moves the app in
  ///   and removes the old one itself, leaving nothing at `staged`. That isn't one step:
  ///   a process that ends during it can leave the destination empty, the old app gone
  ///   and the new one still in the staging folder beside it, which the next
  ///   `Wrappa.init` removes as abandoned.
  static func swap(_ staged: URL, into destination: URL) throws -> Bool {
    let from = staged.path(percentEncoded: false).trimmingSlash
    let to = destination.path(percentEncoded: false).trimmingSlash
    var info = stat()
    if lstat(to, &info) != 0 {
      if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return false }
      throw POSIXError.current
    }
    if renamex_np(from, to, UInt32(RENAME_SWAP)) == 0 { return true }
    guard errno == ENOTSUP || errno == EINVAL else { throw POSIXError.current }
    _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
    return true
  }
}

extension String {
  /// A path without the slash a folder's URL ends with.
  var trimmingSlash: String {
    var text = self
    while text.count > 1, text.hasSuffix("/") { text.removeLast() }
    return text
  }
}
