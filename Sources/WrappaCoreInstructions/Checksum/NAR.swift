import CryptoKit
import Foundation

/// The folder checksum: Nix's NAR serialisation of a folder, hashed with SHA-256
/// (docs/wrapp/instructions/add.md § "ADD" - the folder checksum). wrappa writes NAR itself
/// rather than running Nix: entries sorted by their names' bytes, the executable bit the
/// owner's (`S_IXUSR`), as Nix reads it. The `Tests/Fixtures/hash/` vectors are checked
/// against a second NAR written out byte by byte in the tests; the `nix-hash` cross-check
/// runs only where Nix is installed.
///
/// NAR is a list of strings, each its length as a 64-bit little-endian number, its
/// bytes, and zeros up to a multiple of 8:
///
///     "nix-archive-1" node
///     node = "(" "type" ("regular" ["executable" ""] "contents" <bytes>
///                       | "symlink" "target" <target>
///                       | "directory" ("entry" "(" "name" <name> "node" node ")")*) ")"
///
/// It covers names, contents, the executable bit (the owner's) and links' targets, and
/// leaves out every other permission, owners, times and extended attributes. A folder's
/// entries are sorted by their names' bytes, and names are written as stored, so two
/// names differing only in Unicode normalisation are two names.
package enum NAR {
  /// The folder checksum of a folder, which is read as it is (not followed if a link).
  package static func checksum(of folder: URL) throws -> Checksum {
    var writer = Writer()
    writer.string("nix-archive-1")
    try writer.node(atPath: folder.path(percentEncoded: false))
    return Checksum(digest: writer.hasher.finalize())
  }

  /// Writes the serialisation straight into the hash, never holding a file in memory.
  struct Writer {
    var hasher = SHA256()
    private static let zeros = [UInt8](repeating: 0, count: 8)

    mutating func bytes(_ bytes: some Collection<UInt8>) {
      length(UInt64(bytes.count))
      hasher.update(data: Data(bytes))
      pad(UInt64(bytes.count))
    }

    mutating func string(_ text: String) {
      bytes(Array(text.utf8))
    }

    mutating func length(_ value: UInt64) {
      withUnsafeBytes(of: value.littleEndian) { hasher.update(bufferPointer: $0) }
    }

    mutating func pad(_ count: UInt64) {
      let rest = Int(count % 8)
      if rest != 0 { hasher.update(data: Self.zeros[0..<(8 - rest)]) }
    }

    /// A node, its path as the file system's bytes.
    mutating func node(atPath path: String) throws {
      var info = stat()
      guard lstat(path, &info) == 0 else { throw failure(path, String(cString: strerror(errno))) }
      string("(")
      string("type")
      switch info.st_mode & S_IFMT {
      case S_IFREG:
        string("regular")
        if info.st_mode & S_IXUSR != 0 {
          string("executable")
          string("")
        }
        string("contents")
        try contents(path, size: UInt64(info.st_size))
      case S_IFLNK:
        string("symlink")
        string("target")
        bytes(try linkTarget(path))
      case S_IFDIR:
        string("directory")
        for name in try names(in: path) {
          string("entry")
          string("(")
          string("name")
          bytes(name)
          string("node")
          try node(atPath: path + "/" + String(decoding: name, as: UTF8.self))
          string(")")
        }
      default:
        throw failure(path, "a special file (a FIFO, a socket or a device) can't be hashed")
      }
      string(")")
    }

    /// A file's contents, read as it's hashed; a file whose size changed while it was
    /// read fails rather than hash something it never was.
    mutating func contents(_ path: String, size: UInt64) throws {
      let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
      guard descriptor >= 0 else { throw failure(path, String(cString: strerror(errno))) }
      defer { close(descriptor) }
      length(size)
      var buffer = [UInt8](repeating: 0, count: 1 << 20)
      var total: UInt64 = 0
      while true {
        let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        if count < 0 {
          if errno == EINTR { continue }
          throw failure(path, String(cString: strerror(errno)))
        }
        if count == 0 { break }
        total += UInt64(count)
        guard total <= size else { break }
        hasher.update(data: buffer[0..<count])
      }
      guard total == size else { throw failure(path, "it changed while it was read") }
      pad(size)
    }

    func linkTarget(_ path: String) throws -> [UInt8] {
      var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX) + 1)
      let count = buffer.withUnsafeMutableBufferPointer {
        $0.withMemoryRebound(to: CChar.self) { readlink(path, $0.baseAddress, $0.count) }
      }
      guard count >= 0 else { throw failure(path, String(cString: strerror(errno))) }
      return Array(buffer[0..<count])
    }

    /// A folder's entries' names, as bytes, sorted by their bytes.
    func names(in path: String) throws -> [[UInt8]] {
      guard let folder = opendir(path) else {
        throw failure(path, String(cString: strerror(errno)))
      }
      defer { closedir(folder) }
      var names: [[UInt8]] = []
      while let entry = readdir(folder) {
        let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
          Array(raw.prefix(Int(entry.pointee.d_namlen)))
        }
        if name == [0x2E] || name == [0x2E, 0x2E] { continue }
        names.append(name)
      }
      return names.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func failure(_ path: String, _ reason: String) -> ChecksumError {
      ChecksumError(path: URL(fileURLWithPath: path), reason: reason)
    }
  }
}
