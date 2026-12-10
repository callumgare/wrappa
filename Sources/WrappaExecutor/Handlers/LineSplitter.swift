import Foundation

/// Splits output into lines, as UTF-8, lossily. A line longer than `limit` bytes is cut
/// into pieces of that length, each marked, so a handler writing without line breaks
/// can't grow it without bound.
struct LineSplitter {
  static let limit = 65536
  static let cutMarker = " [cut at 64 KiB]"
  var buffer: [UInt8] = []
  /// How far `buffer` is known to hold no line break.
  var scanned = 0

  mutating func append(_ bytes: ArraySlice<UInt8>) -> [String] {
    buffer.append(contentsOf: bytes)
    var lines: [String] = []
    var start = 0
    while true {
      let end = min(buffer.count, start + Self.limit)
      if let newline = buffer[max(scanned, start)..<end].firstIndex(of: UInt8(ascii: "\n")) {
        lines.append(String(decoding: buffer[start..<newline], as: UTF8.self))
        start = newline + 1
      } else if end - start >= Self.limit {
        lines.append(String(decoding: buffer[start..<end], as: UTF8.self) + Self.cutMarker)
        start = end
      } else {
        scanned = end
        break
      }
    }
    buffer.removeFirst(start)
    scanned -= start
    return lines
  }

  mutating func finish() -> [String] {
    defer {
      buffer = []
      scanned = 0
    }
    return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)]
  }
}
