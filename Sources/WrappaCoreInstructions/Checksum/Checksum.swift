import CryptoKit
import Foundation
import WrappaExtensionKit

/// A checksum, as `ADD --checksum` pins a source: SHA-256, written `sha256:<hex>`
/// (docs/wrapp/instructions/add.md § "ADD").
///
/// What's hashed follows from what's hashed: a file as its bytes, a folder as its NAR
/// serialisation, the folder checksum.
public struct Checksum: Sendable, Hashable, Codable, CustomStringConvertible {
  /// The SHA-256, in lower-case hex.
  public let sha256: String

  /// A checksum from its hex, any case.
  public init?(sha256 hex: String) {
    let lower = hex.lowercased()
    guard lower.count == 64, lower.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
      return nil
    }
    sha256 = lower
  }

  /// A checksum as written: `sha256:<hex>`.
  public init?(_ text: String) {
    guard text.lowercased().hasPrefix("sha256:") else { return nil }
    self.init(sha256: String(text.dropFirst("sha256:".count)))
  }

  init(digest: SHA256.Digest) {
    sha256 = digest.map { String(format: "%02x", $0) }.joined()
  }

  /// `sha256:<hex>`, as `--checksum` takes it.
  public var description: String { "sha256:\(sha256)" }

  /// The checksum `ADD --checksum` takes for a path: a file's bytes, or a folder's NAR
  /// serialisation. The path given is followed when it's a symlink, as an `ADD`'s source
  /// is resolved; a symlink in a folder is hashed as one (docs/cli/hash.md § "wrappa hash").
  public static func of(_ path: URL) async throws -> Checksum {
    try await Task.detached { try ofSynchronously(path) }.value
  }

  /// `of(_:)`, on the caller's thread.
  package static func ofSynchronously(_ path: URL) throws -> Checksum {
    var info = stat()
    // stat, not lstat: the path given is followed.
    guard stat(path.path(percentEncoded: false), &info) == 0 else {
      throw ChecksumError(path: path, reason: String(cString: strerror(errno)))
    }
    switch info.st_mode & S_IFMT {
    case S_IFREG: return try ofFile(path)
    // The folder a link given leads to; links in it are hashed as links.
    case S_IFDIR: return try NAR.checksum(of: Access.realPath(path))
    default: throw ChecksumError(path: path, reason: "it's neither a file nor a folder")
    }
  }

  /// A file's bytes, as `shasum -a 256` hashes them.
  package static func ofFile(_ file: URL) throws -> Checksum {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
      hasher.update(data: chunk)
    }
    return Checksum(digest: hasher.finalize())
  }
}

/// A path that couldn't be hashed, all of it.
public struct ChecksumError: Error, Sendable, CustomStringConvertible {
  public var path: URL
  public var reason: String

  public var description: String { "can't hash \(path.path(percentEncoded: false)): \(reason)" }
}
