import CWrappaSystem
import Foundation
import WrappaExtensionKit

/// wrappa's own unpackers (docs/wrapp/instructions/add.md § "ADD" - `--unpack`): the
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

  /// What an archive unpacks to, in bytes, its entries' sizes added up from its listing,
  /// with nothing extracted; nil where the listing doesn't give them: a disk image, a lone
  /// compressed file, or one libarchive can't read
  /// (docs/building/planning.md § "The space it needs").
  package static func listedSize(of archive: URL) -> Int64? {
    guard (try? kind(of: archive)) == .other, let reader = try? ArchiveReader(archive, raw: false)
    else { return nil }
    var total: Int64 = 0
    var entries = 0
    while let entry = try? reader.next() {
      entries += 1
      guard entry.size >= 0 else { return nil }
      total += entry.size
    }
    return entries > 0 ? total : nil
  }

  /// Unpacks all of an archive into a folder, which is made if it's missing. Fails,
  /// naming the entry, for one with an absolute path or `..` in it, or one that would be
  /// written through a link; a symlink is kept as it is.
  package static func unpackAll(
    _ archive: URL, into folder: URL, temporary: URL, acceptLicense: Bool = false
  ) throws {
    switch try kind(of: archive) {
    case .zstd: throw zstdRefusal(archive)
    case .diskImage:
      try DiskImage.withAttached(archive, temporary: temporary, acceptLicense: acceptLicense) {
        volume in
        try DiskImage.copyVolume(volume, into: folder)
      }
    case .other:
      let writer = try EntryWriter(root: folder)
      try read(archive) { entry, reader in try writer.write(entry, from: reader) }
      try writer.finish()
    }
  }

  /// Takes one file or folder out of an archive, at its path in it, into a folder under its
  /// own name. Returns where it was put. Fails when the archive doesn't hold it.
  package static func extract(
    _ path: String, from archive: URL, into folder: URL, temporary: URL,
    acceptLicense: Bool = false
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
      try DiskImage.withAttached(archive, temporary: temporary, acceptLicense: acceptLicense) {
        volume in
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
      if try holdsFolder(wanted, archive) {
        try extractFolder(wanted, from: archive, to: target)
      } else {
        try extractEntry(wanted, path: path, from: archive, to: target)
      }
      return target
    }
  }

  /// Whether the path in an archive is a folder: an entry of its own that's one, or entries
  /// beneath it, as a zip may hold a folder's files with no entry for the folder itself.
  static func holdsFolder(_ wanted: [String], _ archive: URL) throws -> Bool {
    var folder = false
    try read(archive) { entry, _ in
      guard !folder, let parts = try? ArchivePath.parts(entry.path, entry: entry.path),
        parts.starts(with: wanted)
      else { return }
      folder = parts.count > wanted.count || entry.type == WRAPPA_AE_IFDIR
    }
    return folder
  }

  /// Writes a folder in an archive, and everything beneath it, to `target`, as unpacking
  /// all of an archive writes its entries: never outside it, never through a link
  /// (docs/wrapp/instructions/add.md § "ADD" - given a path, just that file or folder).
  static func extractFolder(_ wanted: [String], from archive: URL, to target: URL) throws {
    let writer = try EntryWriter(root: target)
    try read(archive) { entry, reader in
      let parts = try ArchivePath.parts(entry.path, entry: entry.path)
      guard parts.starts(with: wanted) else { return }
      var inside = entry
      inside.path = parts.dropFirst(wanted.count).joined(separator: "/")
      // A hard link to a file beneath the folder is to that file as unpacked.
      if let hardlink = entry.hardlink,
        let linked = try? ArchivePath.parts(hardlink, entry: entry.path),
        linked.starts(with: wanted)
      {
        inside.hardlink = linked.dropFirst(wanted.count).joined(separator: "/")
      }
      try writer.write(inside, from: reader)
    }
    try writer.finish()
  }

  /// Writes the entry at `wanted` to `target`. A hard link with no data of its own is
  /// followed to the entry holding its data, read again from the start, as a tar keeps
  /// a file's data with its first name only.
  static func extractEntry(_ wanted: [String], path: String, from archive: URL, to target: URL)
    throws
  {
    var looking = wanted
    var seen: Set<[String]> = []
    while seen.insert(looking).inserted {
      var found = false
      var linked: [String]?
      try read(archive) { entry, reader in
        guard !found, (try? ArchivePath.parts(entry.path, entry: entry.path)) == looking else {
          return
        }
        found = true
        if let hardlink = entry.hardlink, entry.size <= 0 {
          linked = try ArchivePath.parts(hardlink, entry: entry.path)
          guard linked?.isEmpty == false else {
            throw Refusal(
              "the archive's entry \(entry.path) is a hard link to \(hardlink), which names no file"
            )
          }
          return
        }
        guard entry.type == WRAPPA_AE_IFREG else {
          throw Refusal("\(path) in \(archive.lastPathComponent) isn't a file")
        }
        try EntryWriter.writeFile(at: target, perm: entry.perm, from: reader, entry: entry.path)
      }
      guard found else { throw Refusal("\(path) isn't in \(archive.lastPathComponent)") }
      guard let linked else { return }
      looking = linked
    }
    throw Refusal(
      "\(path) in \(archive.lastPathComponent) is a hard link that leads back to itself")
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
    /// The size of the data stored with it; a hard link's is usually none.
    var size: Int64 = 0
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
      try readSingleFile(archive, notAnArchive: failure.message, each)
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
  /// `notAnArchive` is libarchive's error reading it as an archive, shown when it isn't a
  /// compressed file either.
  static func readSingleFile(
    _ archive: URL, notAnArchive: String, _ each: (Entry, ArchiveReader) throws -> Void
  ) throws {
    let reader = try? ArchiveReader(archive, raw: true)
    guard let reader, var entry = try? reader.next(), reader.isCompressed else {
      throw Refusal(
        "\(archive.lastPathComponent) isn't an archive wrappa's own unpackers know: nothing can unpack it (libarchive: \(notAnArchive))"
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
