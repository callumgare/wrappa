import CWrappaSystem
import Foundation
import WrappaExtensionKit

/// wrappa's own unpackers (docs/wrappfile/instructions.md § "ADD" - `--unpack`): the
/// formats macOS unpacks itself, recognised from their contents, not their names.
///
/// - zip (a self-extracting one too), 7z, RAR, cab, tar plain or compressed, cpio, xar
///   and ISO 9660 through macOS's own libarchive, in-process;
/// - a single file compressed with gzip, bzip2 or xz through libarchive's raw format,
///   named as the archive is without its extension;
/// - a disk image through `diskutil`/`hdiutil` ([DiskImage]).
///
/// zstd is refused: macOS's libarchive unpacks it only by running a `zstd` program,
/// which macOS doesn't have.
package enum Unpacker {
  /// What an archive is, by its first and last bytes.
  package enum Kind: Equatable, Sendable {
    case diskImage
    case zstd
    /// Something libarchive may know.
    case other
  }

  /// Recognises a file by its contents.
  package static func kind(of file: URL) throws -> Kind {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let head = try handle.read(upToCount: 4) ?? Data()
    if head.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) { return .zstd }
    // A UDIF disk image ends in a 512-byte trailer starting `koly`.
    let size = try handle.seekToEnd()
    if size >= 512 {
      try handle.seek(toOffset: size - 512)
      if let trailer = try handle.read(upToCount: 4), trailer == Data("koly".utf8) {
        return .diskImage
      }
    }
    return .other
  }

  /// Unpacks all of an archive into a folder, which is made if it's missing. Fails,
  /// naming the entry, for one with an absolute path or `..` in it, or one that would be
  /// written through a link; a symlink is kept as it is.
  package static func unpackAll(_ archive: URL, into folder: URL, temporary: URL) throws {
    switch try kind(of: archive) {
    case .zstd: throw zstdRefusal(archive)
    case .diskImage:
      try DiskImage.withAttached(archive, temporary: temporary) { volume in
        try DiskImage.copyVolume(volume, into: folder)
      }
    case .other:
      let writer = try EntryWriter(root: folder)
      try read(archive) { entry, reader in try writer.write(entry, from: reader) }
      try writer.finish()
    }
  }

  /// Takes one file out of an archive, at its path in it, into a folder under its own
  /// name. Returns where it was put. Fails when the archive doesn't hold it.
  package static func extract(
    _ path: String, from archive: URL, into folder: URL, temporary: URL
  ) throws -> URL {
    let wanted = try ArchivePath.parts(path, entry: path)
    guard let name = wanted.last else {
      throw Refusal("--unpack=\(path) names no file in the archive")
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let target = folder.appending(path: name)
    switch try kind(of: archive) {
    case .zstd: throw zstdRefusal(archive)
    case .diskImage:
      try DiskImage.withAttached(archive, temporary: temporary) { volume in
        let source = volume.appending(path: wanted.joined(separator: "/"))
        let real = Access.realPath(source).pathComponents
        guard real.starts(with: Access.realPath(volume).pathComponents),
          FileManager.default.fileExists(atPath: source.path(percentEncoded: false))
        else {
          throw Refusal("\(path) isn't in \(archive.lastPathComponent)")
        }
        try FileManager.default.copyItem(at: source, to: target)
      }
      return target
    case .other:
      var found = false
      try read(archive) { entry, reader in
        guard !found, (try? ArchivePath.parts(entry.path, entry: entry.path)) == wanted else {
          return
        }
        guard entry.hardlink == nil, entry.type == WRAPPA_AE_IFREG else {
          throw Refusal("\(path) in \(archive.lastPathComponent) isn't a file")
        }
        try EntryWriter.writeFile(at: target, perm: entry.perm, from: reader, entry: entry.path)
        found = true
      }
      guard found else { throw Refusal("\(path) isn't in \(archive.lastPathComponent)") }
      return target
    }
  }

  static func zstdRefusal(_ archive: URL) -> Refusal {
    Refusal(
      "\(archive.lastPathComponent) is compressed with zstd, which wrappa's own unpackers don't "
        + "unpack (macOS has no zstd program): register an unpacker for it (REGISTER UNPACKER)")
  }

  /// One entry of an archive, as read.
  struct Entry {
    var path: String
    var type: mode_t
    var perm: mode_t
    var symlink: String?
    var hardlink: String?
  }

  /// Reads each entry of an archive in turn, first as one of the archive formats, then,
  /// for a single compressed file, as libarchive's raw format.
  static func read(_ archive: URL, _ each: (Entry, ArchiveReader) throws -> Void) throws {
    let reader: ArchiveReader
    let first: Entry?
    do {
      reader = try ArchiveReader(archive, raw: false)
      first = try reader.next()
    } catch let failure as ArchiveReader.Failure where failure.atFirstHeader {
      try readSingleFile(archive, each)
      return
    }
    guard var entry = first else { return }
    while true {
      try each(entry, reader)
      guard let next = try reader.next() else { return }
      entry = next
    }
  }

  /// A single file compressed with gzip, bzip2 or xz unpacks to that one file, named as
  /// the archive is without its `.gz`, `.bz2` or `.xz`.
  static func readSingleFile(_ archive: URL, _ each: (Entry, ArchiveReader) throws -> Void)
    throws
  {
    let reader = try? ArchiveReader(archive, raw: true)
    guard let reader, var entry = try? reader.next(), reader.isCompressed else {
      throw Refusal(
        "\(archive.lastPathComponent) isn't an archive wrappa's own unpackers know: nothing can unpack it"
      )
    }
    var name = archive.lastPathComponent
    for suffix in [".gz", ".bz2", ".xz", ".lzma", ".Z", ".tgz"]
    where name.lowercased().hasSuffix(suffix.lowercased()) && name.count > suffix.count {
      name = String(name.dropLast(suffix.count))
      break
    }
    entry.path = name
    entry.type = WRAPPA_AE_IFREG
    entry.perm = 0o644
    try each(entry, reader)
  }
}

/// A libarchive reader, open on one file, with the formats and filters wrappa's own
/// unpackers take (no external programs: no zstd, lz4 or lrzip).
final class ArchiveReader {
  let archive: OpaquePointer
  private var headers = 0

  struct Failure: Error, CustomStringConvertible {
    var message: String
    var atFirstHeader: Bool
    var description: String { message }
  }

  init(_ file: URL, raw: Bool) throws {
    guard let archive = archive_read_new() else { throw Refusal("libarchive couldn't start") }
    self.archive = archive
    for support in [
      archive_read_support_filter_gzip, archive_read_support_filter_bzip2,
      archive_read_support_filter_xz, archive_read_support_filter_lzma,
      archive_read_support_filter_compress,
    ] {
      _ = support(archive)
    }
    if raw {
      _ = archive_read_support_format_raw(archive)
    } else {
      for support in [
        archive_read_support_format_zip, archive_read_support_format_7zip,
        archive_read_support_format_rar, archive_read_support_format_rar5,
        archive_read_support_format_cab, archive_read_support_format_tar,
        archive_read_support_format_cpio, archive_read_support_format_xar,
        archive_read_support_format_iso9660,
      ] {
        _ = support(archive)
      }
    }
    let opened = file.path(percentEncoded: false).withCString {
      archive_read_open_filename(archive, $0, 1 << 16)
    }
    guard opened == WRAPPA_ARCHIVE_OK else {
      // deinit frees it.
      let message = errorText
      throw Failure(
        message: "\(file.lastPathComponent) can't be read: \(message)", atFirstHeader: true)
    }
  }

  deinit {
    archive_read_free(archive)
  }

  var errorText: String {
    archive_error_string(archive).map { String(cString: $0) } ?? "unknown error"
  }

  /// Whether a filter (a compressor) was found, for the raw format: an uncompressed file
  /// read raw is just a file, not an archive.
  var isCompressed: Bool {
    archive_filter_count(archive) > 1
      || archive_filter_code(archive, 0) != WRAPPA_ARCHIVE_FILTER_NONE
  }

  /// The next entry, or nil at the end.
  func next() throws -> Unpacker.Entry? {
    var entry: OpaquePointer?
    let status = archive_read_next_header(archive, &entry)
    headers += 1
    if status == WRAPPA_ARCHIVE_EOF { return nil }
    guard status == WRAPPA_ARCHIVE_OK || status == WRAPPA_ARCHIVE_WARN, let entry else {
      throw Failure(message: errorText, atFirstHeader: headers == 1)
    }
    let path = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry)
    return Unpacker.Entry(
      path: path.map { String(cString: $0) } ?? "",
      type: archive_entry_filetype(entry) & WRAPPA_AE_IFMT,
      perm: archive_entry_perm(entry) & 0o777,
      symlink: (archive_entry_symlink_utf8(entry) ?? archive_entry_symlink(entry)).map {
        String(cString: $0)
      },
      hardlink: (archive_entry_hardlink_utf8(entry) ?? archive_entry_hardlink(entry)).map {
        String(cString: $0)
      })
  }

  /// Writes the current entry's data to an open file.
  func data(into descriptor: Int32) throws {
    let status = archive_read_data_into_fd(archive, descriptor)
    guard status == WRAPPA_ARCHIVE_OK || status == WRAPPA_ARCHIVE_WARN else {
      throw Refusal(errorText)
    }
  }
}

/// Paths in an archive.
enum ArchivePath {
  /// An entry's path as its parts, `.` and empty parts taken out. Fails for an absolute
  /// path or one with `..` in it, naming the entry
  /// (docs/wrappfile/instructions.md § "ADD" - an entry is never put outside `<dest>`).
  static func parts(_ path: String, entry: String) throws -> [String] {
    if path.hasPrefix("/") {
      throw Refusal(
        "the archive's entry \(entry) has an absolute path: nothing is unpacked outside <dest>")
    }
    let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    if parts.contains("..") {
      throw Refusal(
        "the archive's entry \(entry) has .. in its path: nothing is unpacked outside <dest>")
    }
    return parts.filter { $0 != "." }
  }
}

/// Writes an archive's entries under a folder, never outside it and never through a link,
/// as libarchive's `SECURE_NODOTDOT`, `SECURE_NOABSOLUTEPATHS` and `SECURE_SYMLINKS` would.
final class EntryWriter {
  let root: URL
  private var folders: [(path: String, perm: mode_t)] = []

  init(root: URL) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    self.root = Access.realPath(root)
  }

  func write(_ entry: Unpacker.Entry, from reader: ArchiveReader) throws {
    let parts = try ArchivePath.parts(entry.path, entry: entry.path)
    guard !parts.isEmpty else { return }  // the archive's own top, `./`
    let parent = try folder(Array(parts.dropLast()), entry: entry.path)
    let target = parent + "/" + parts.last!
    if let hardlink = entry.hardlink {
      let linked = try ArchivePath.parts(hardlink, entry: entry.path)
      let source = try folder(Array(linked.dropLast()), entry: entry.path) + "/" + linked.last!
      try clear(target, entry: entry.path)
      guard link(source, target) == 0 else {
        throw Refusal("the archive's entry \(entry.path) can't be linked: \(Self.errnoText)")
      }
      return
    }
    switch entry.type {
    case WRAPPA_AE_IFDIR:
      var info = stat()
      if lstat(target, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFDIR else {
          throw Refusal("the archive's entry \(entry.path) is a folder where something else is")
        }
      } else if mkdir(target, 0o755) != 0 {
        throw Refusal("the archive's entry \(entry.path) can't be made: \(Self.errnoText)")
      }
      folders.append((target, entry.perm))
    case WRAPPA_AE_IFREG:
      try clear(target, entry: entry.path)
      try Self.writeFile(
        at: URL(fileURLWithPath: target), perm: entry.perm, from: reader, entry: entry.path)
    case WRAPPA_AE_IFLNK:
      try clear(target, entry: entry.path)
      // Kept as it is; one leading out of the app fails the build as any does.
      guard symlink(entry.symlink ?? "", target) == 0 else {
        throw Refusal("the archive's entry \(entry.path) can't be made: \(Self.errnoText)")
      }
    default:
      throw Refusal(
        "the archive's entry \(entry.path) is a special file (a FIFO, a socket or a device), which an app can't hold"
      )
    }
  }

  /// Folders' own permissions, set last, deepest first, so a read-only folder doesn't stop
  /// its contents being written.
  func finish() throws {
    for folder in folders.reversed() {
      chmod(folder.path, folder.perm | S_IRWXU)
    }
  }

  /// The folder at parts under the root, made where it's missing; fails if any part is a
  /// link or a file.
  private func folder(_ parts: [String], entry: String) throws -> String {
    var path = root.path(percentEncoded: false)
    if path.hasSuffix("/") { path.removeLast() }
    for part in parts {
      path += "/" + part
      var info = stat()
      if lstat(path, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFDIR else {
          throw Refusal(
            "the archive's entry \(entry) would be written through a link or a file (\(part)): nothing is unpacked outside <dest>"
          )
        }
      } else if mkdir(path, 0o755) != 0 {
        throw Refusal("the archive's entry \(entry) can't be made: \(Self.errnoText)")
      }
    }
    return path
  }

  /// Removes a file or link where an entry goes, as a later entry replaces an earlier one;
  /// never a folder.
  private func clear(_ path: String, entry: String) throws {
    var info = stat()
    guard lstat(path, &info) == 0 else { return }
    guard info.st_mode & S_IFMT != S_IFDIR else {
      throw Refusal("the archive's entry \(entry) is a file where a folder is")
    }
    unlink(path)
  }

  /// Writes the reader's current entry to a new file, with its permissions.
  static func writeFile(at url: URL, perm: mode_t, from reader: ArchiveReader, entry: String)
    throws
  {
    let descriptor = open(
      url.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else {
      throw Refusal("the archive's entry \(entry) can't be written: \(errnoText)")
    }
    defer { close(descriptor) }
    do {
      try reader.data(into: descriptor)
    } catch {
      throw Refusal("the archive's entry \(entry) can't be read: \(error)")
    }
    fchmod(descriptor, perm & 0o777)
  }

  static var errnoText: String { String(cString: strerror(errno)) }
}
