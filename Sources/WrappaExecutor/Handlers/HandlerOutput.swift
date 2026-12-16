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
  /// Takes what the handler wrote out of its reach before it's checked: renamed, by the
  /// folder it's in, held open so no link put in its place since leads elsewhere, into a
  /// new folder in `aside`, one only wrappa writes, where it's then checked as its own.
  /// So nothing the handler left running (a child that called `setsid`) can change it
  /// between the check and wrappa taking it. Answers where it is now.
  package static func take(
    _ written: URL, in folder: URL, aside: URL, by: String, url: String
  ) throws -> URL {
    let shown = written.path(percentEncoded: false)
    let name = written.lastPathComponent
    let parent = written.deletingLastPathComponent()
    let inside = Access.realPath(folder).pathComponents
    let outside = ExecuteFailed(
      "the path scheme \(by) wrote \(url) at \(shown), outside its temporary folder")
    guard !name.isEmpty, name != ".", name != ".." else { throw outside }
    let from = open(parent.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard from >= 0 else {
      // A folder that's a link is never followed out of the temporary folder.
      if errno == ELOOP || errno == ENOTDIR { throw outside }
      throw ExecuteFailed("the path scheme \(by) wrote nothing for \(url) at \(shown)")
    }
    defer { close(from) }
    // The folder as opened, wherever a link led: it must be the temporary folder or in it.
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(from, F_GETPATH, &buffer) == 0 else { throw outside }
    let opened = URL(
      fileURLWithPath: String(
        decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    ).standardizedFileURL
    guard Access.realPath(opened).pathComponents.starts(with: inside) else { throw outside }
    let taken = aside.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: taken, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let into = open(taken.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard into >= 0 else {
      throw ExecuteFailed("wrappa couldn't take \(url) from the path scheme \(by)")
    }
    defer { close(into) }
    guard renameat(from, name, into, name) == 0 else {
      if errno == ENOENT {
        throw ExecuteFailed("the path scheme \(by) wrote nothing for \(url) at \(shown)")
      }
      throw ExecuteFailed(
        "wrappa couldn't take \(url) from the path scheme \(by): \(String(cString: strerror(errno)))"
      )
    }
    let moved = taken.appending(path: name)
    do {
      try check(moved, in: taken, by: by, url: url, shown: shown)
    } catch {
      try? FileManager.default.removeItem(at: taken)
      throw error
    }
    return moved
  }

  /// Fails, saying why, unless `written` is a file or folder `by` wrote for `url` inside
  /// `folder`.
  /// `shown` is where the handler wrote it, when it's been taken since.
  package static func check(
    _ written: URL, in folder: URL, by: String, url: String, shown: String? = nil
  ) throws {
    let shown = shown ?? written.path(percentEncoded: false)
    let real = Access.realPath(written).pathComponents
    let inside = Access.realPath(folder).pathComponents
    guard real.starts(with: inside), real.count > inside.count else {
      throw ExecuteFailed(
        "the path scheme \(by) wrote \(url) at \(shown), outside its temporary folder")
    }
    var status = stat()
    guard lstat(written.path(percentEncoded: false), &status) == 0 else {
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
