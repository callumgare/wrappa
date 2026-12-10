import Foundation

/// How a registered unpacker's matchers are tried on an archive: its name's ending,
/// ignoring case, and its first bytes
/// (docs/extensions/extension-points.md § "REGISTER UNPACKER").
package enum UnpackerMatching {
  /// How many of a file's first bytes are read for a `--magic`: more than any is long.
  package static let firstBytesRead = 64

  /// A file's first bytes, or nil when it can't be read.
  package static func firstBytes(of file: URL) -> [UInt8]? {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: firstBytesRead) else { return nil }
    return [UInt8](data)
  }

  /// Whether a name ends with one of the extensions, ignoring case.
  package static func matches(name: String, extensions: [String]) -> Bool {
    extensions.contains { !$0.isEmpty && name.lowercased().hasSuffix($0.lowercased()) }
  }

  /// Whether first bytes begin with one of the magics.
  package static func matches(firstBytes: [UInt8], magic: [[UInt8]]) -> Bool {
    magic.contains { !$0.isEmpty && firstBytes.starts(with: $0) }
  }
}
