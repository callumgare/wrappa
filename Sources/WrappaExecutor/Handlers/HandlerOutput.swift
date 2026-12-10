import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What a path scheme's handler wrote for a download, checked before wrappa takes it: a
/// file or a folder of its own, inside the temporary folder it was given, never a link,
/// nor a file with another name somewhere (a hard link), which would be what the
/// handler could reach but not what it wrote; inside a folder, the same of every file,
/// links kept as links, as `ADD` copies them
/// (docs/extensions/extension-protocol.md § "Resolving").
package enum HandlerOutput {
  /// Fails, saying why, unless `written` is a file or folder `by` wrote for `url` inside
  /// `folder`.
  package static func check(_ written: URL, in folder: URL, by: String, url: String) throws {
    let shown = written.path(percentEncoded: false)
    let real = Access.realPath(written).pathComponents
    let inside = Access.realPath(folder).pathComponents
    guard real.starts(with: inside), real.count > inside.count else {
      throw ExecuteFailed(
        "the path scheme \(by) wrote \(url) at \(shown), outside its temporary folder")
    }
    var status = stat()
    guard lstat(shown, &status) == 0 else {
      throw ExecuteFailed("the path scheme \(by) wrote nothing for \(url) at \(shown)")
    }
    switch status.st_mode & S_IFMT {
    case S_IFREG:
      try checkFile(status, at: shown, by: by, url: url)
    case S_IFDIR:
      try checkFolder(written, by: by, url: url)
    default:
      throw ExecuteFailed(
        "the path scheme \(by) didn't write \(url) as a file or a folder at \(shown)")
    }
  }

  private static func checkFile(_ status: stat, at path: String, by: String, url: String)
    throws
  {
    guard status.st_nlink == 1 else {
      throw ExecuteFailed(
        "the path scheme \(by) wrote \(url) with a file that has another name (a hard "
          + "link), \(path): a download is a file of its own")
    }
  }

  /// Every entry of a folder, not following links: a file of its own, a folder, or a
  /// link, which is copied as a link.
  private static func checkFolder(_ folder: URL, by: String, url: String) throws {
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(
        atPath: folder.path(percentEncoded: false))
    } catch {
      throw ExecuteFailed("the path scheme \(by)'s folder for \(url) can't be read: \(error)")
    }
    for name in names {
      let entry = folder.appending(path: name)
      let path = entry.path(percentEncoded: false)
      var status = stat()
      guard lstat(path, &status) == 0 else {
        throw ExecuteFailed("the path scheme \(by)'s folder for \(url) can't be read: \(path)")
      }
      switch status.st_mode & S_IFMT {
      case S_IFREG: try checkFile(status, at: path, by: by, url: url)
      case S_IFDIR: try checkFolder(entry, by: by, url: url)
      case S_IFLNK: continue
      default:
        throw ExecuteFailed(
          "the path scheme \(by) wrote \(url) with \(path), which is neither a file, a folder "
            + "nor a link")
      }
    }
  }
}
