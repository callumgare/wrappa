import Darwin
import Foundation
import WrappaCoreInstructions

/// Putting a staged app in place (docs/swift-api.md § "Installing").
enum Installing {
  /// Fails unless `replacing` allows what's at the destination: nothing, an app with the
  /// same bundle id (`.sameBundleID`), or anything (`.anything`). Returns whether
  /// something is there. A destination that's a symbolic link is refused, never followed.
  /// docs/swift-api.md § "Describing a build" - checked before the first step, and again
  /// when the app is installed.
  @discardableResult
  static func check(
    _ destination: URL, replacing: BuildRequest.Destination.Replacing, appID: String
  ) throws -> Bool {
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

  /// The person's processes whose executable is inside an app's bundle: the app's own,
  /// and any it started from inside it. Another account's can't be seen without root
  /// (docs/swift-api.md § "Installing").
  static func processes(inside app: URL) -> [WrappaError.RunningProcess] {
    guard let real = realpath(app.path(percentEncoded: false), nil) else { return [] }
    let root = String(cString: real)
    free(real)
    let prefix = root.hasSuffix("/") ? root : root + "/"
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
      let path = String(cString: buffer)
      if path.hasPrefix(prefix) {
        running.append(.init(pid: pid, executable: path))
      }
    }
    return running.sorted { $0.pid < $1.pid }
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

  /// Swaps the app at `staged`, on the destination's volume, into place in one step: a
  /// rename where nothing is there, or the two swapped (`renamex_np`'s `RENAME_SWAP`,
  /// or `replaceItemAt` where the volume can't swap), the old app left at `staged` to be
  /// removed. Returns whether something was replaced.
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
