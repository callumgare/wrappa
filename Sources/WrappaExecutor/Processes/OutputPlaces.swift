import Foundation

/// Which stream each piece of a process's `output` file came from, kept beside it: what
/// tells lines of `stdout` from lines of `stderr` in the order both were written.
struct OutputPlaces: Sendable {
  static let fileName = "output-places"
  /// A record's bytes: where its piece ends in `output`, then its stream.
  private static let size = 9

  private let file: URL
  private var offset: UInt64 = 0
  private var records: [(end: UInt64, stream: OutputStream)] = []

  /// Those of the process whose `output` file is `output`.
  init(output: URL) {
    file = output.deletingLastPathComponent().appending(path: Self.fileName)
  }

  static func record(_ stream: OutputStream, endingAt end: UInt64) -> Data {
    withUnsafeBytes(of: end.littleEndian) { Data($0) } + [stream == .stdout ? 0 : 1]
  }

  /// Reads the records written since the last read.
  mutating func update() {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return }
    defer { try? handle.close() }
    try? handle.seek(toOffset: offset)
    let bytes = [UInt8]((try? handle.readToEnd()) ?? Data())
    var index = 0
    while index + Self.size <= bytes.count {
      let end = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[index + $1]) << (8 * UInt64($1)) }
      records.append((end, bytes[index + 8] == 0 ? .stdout : .stderr))
      index += Self.size
    }
    offset += UInt64(index)
  }

  /// The stream the byte at `position` came from. Asked in order: what's before it is
  /// forgotten.
  mutating func stream(at position: UInt64) -> OutputStream? {
    let passed = records.prefix { $0.end <= position }.count
    records.removeFirst(passed)
    return records.first?.stream
  }
}
