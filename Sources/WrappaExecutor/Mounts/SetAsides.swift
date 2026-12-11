import Darwin
import Foundation

/// What a mount type's place steps had set aside: each moved beside where it was, on the
/// same volume, and put back once the mount's last remove step has run, whatever
/// happened.
///
/// docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
package actor SetAsides {
  private var moved: [(original: URL, aside: URL)] = []

  package init() {}

  /// Whether a path a handler asked to set aside names a place: absolute, and its last
  /// component a name, never `.`, `..` or empty (`/a/b/`), which would name the folder
  /// above, or the one itself by another spelling.
  package static func namesAPlace(_ path: String) -> Bool {
    guard path.hasPrefix("/") else { return false }
    let last = path.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
    return ![".", "..", ""].contains(last)
  }

  /// Moves what's at a path aside, so the path is free; nothing there is free already.
  package func setAside(_ path: URL) throws {
    var info = stat()
    guard lstat(path.path(percentEncoded: false), &info) == 0 else { return }
    let aside = path.deletingLastPathComponent().appending(
      path: ".\(path.lastPathComponent).wrappa-set-aside-\(UUID().uuidString)")
    try FileManager.default.moveItem(at: path, to: aside)
    moved.append((path, aside))
  }

  /// Puts each back, newest first, in place of whatever is at its path now: what failed,
  /// each a message.
  package func putBack() -> [String] {
    var failed: [String] = []
    for (original, aside) in moved.reversed() {
      var info = stat()
      if lstat(original.path(percentEncoded: false), &info) == 0 {
        do {
          try FileManager.default.removeItem(at: original)
        } catch {
          failed.append(
            "\(original.path(percentEncoded: false)) couldn't be cleared to put back what was "
              + "set aside: \(error.localizedDescription)")
          continue
        }
      }
      do {
        try FileManager.default.moveItem(at: aside, to: original)
      } catch {
        failed.append(
          "what was set aside at \(original.path(percentEncoded: false)) couldn't be put back: "
            + error.localizedDescription)
      }
    }
    moved = []
    return failed
  }
}
