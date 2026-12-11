import Darwin
import Foundation

/// Removing what's at a path, a folder with all it holds, without ever crossing onto
/// another volume: what's put back in place of a set-aside path may be a mount point, or
/// hold one, that a crash left attached, and a volume's contents are never wrappa's to
/// remove.
///
/// docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
package enum OneDeviceRemoval {
  /// A path's device, its link's own rather than what it points to: nil when nothing's
  /// there.
  package typealias Device = @Sendable (String) -> dev_t?

  /// `lstat`'s `st_dev`.
  package static let device: Device = { path in
    var info = stat()
    return lstat(path, &info) == 0 ? info.st_dev : nil
  }

  /// A path found on another device than the folder holding what was to be removed.
  package struct OnAnotherDevice: Error, CustomStringConvertible {
    package var path: String
    package var description: String {
      "\(path) is on another volume (a mount point), so nothing is removed"
    }
  }

  /// What couldn't be removed.
  package struct Failed: Error, CustomStringConvertible {
    package var path: String
    package var reason: String
    package var description: String { "\(path) couldn't be removed: \(reason)" }
  }

  /// The first path in what's at `path`, itself included, on another device than the
  /// folder it's in; nil when there's none, or nothing's there. Only reads.
  package static func firstOnAnotherDevice(in path: String, device: Device = device) throws
    -> String?
  {
    let path = trimmed(path)
    guard let home = device((path as NSString).deletingLastPathComponent) else { return nil }
    return try first(path, home, device)
  }

  /// Removes what's at `path`, refusing before anything is removed when any of it is on
  /// another device than the folder it's in, and again at any entry found on one as it
  /// goes, so what's on another volume is never removed.
  package static func remove(_ path: String, device: Device = device) throws {
    let path = trimmed(path)
    guard let home = device((path as NSString).deletingLastPathComponent) else { return }
    if let found = try first(path, home, device) { throw OnAnotherDevice(path: found) }
    try removeTree(path, home, device)
  }

  /// A path with no trailing `/`, as a folder's URL gives it, so what's in it is named
  /// as `lstat` would find it.
  private static func trimmed(_ path: String) -> String {
    var path = path
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    return path
  }

  private static func first(_ path: String, _ home: dev_t, _ device: Device) throws -> String? {
    guard let here = device(path) else { return nil }
    if here != home { return path }
    guard isFolder(path) else { return nil }
    for name in try FileManager.default.contentsOfDirectory(atPath: path).sorted() {
      if let found = try first(path + "/" + name, home, device) { return found }
    }
    return nil
  }

  private static func removeTree(_ path: String, _ home: dev_t, _ device: Device) throws {
    guard let here = device(path) else { return }
    guard here == home else { throw OnAnotherDevice(path: path) }
    if isFolder(path) {
      for name in try FileManager.default.contentsOfDirectory(atPath: path) {
        try removeTree(path + "/" + name, home, device)
      }
      guard rmdir(path) == 0 || errno == ENOENT else {
        throw Failed(path: path, reason: String(cString: strerror(errno)))
      }
    } else {
      guard unlink(path) == 0 || errno == ENOENT else {
        throw Failed(path: path, reason: String(cString: strerror(errno)))
      }
    }
  }

  /// A folder, not a link to one.
  private static func isFolder(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
  }
}
