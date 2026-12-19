import Foundation
import WrappaExtensionKit

/// `LOG <path> MATCHES "<regex>"` or `CONTAINS "<text>"`: each line written after it's
/// armed, read in order, so none is missed.
///
/// A line ends at a line feed, a carriage return followed by one, or a carriage return
/// alone, as a progress bar redraws its line with one. A line longer than
/// ``longestLine`` bytes is read as one at that length, so a file with no line break
/// doesn't grow what's kept without end. A file that starts with a UTF-16 byte order mark
/// is read as UTF-16.
package struct LogProbe: WatcherProbe {
  package enum Match: Sendable {
    case contains(String)
    case regex(String)
  }

  /// How the file's text is written: found from its first bytes.
  enum Encoding: Sendable {
    case utf8, utf16LittleEndian, utf16BigEndian

    var width: Int { self == .utf8 ? 1 : 2 }
  }

  /// The most read at once, so a poll stays short; the rest is read at the next.
  static let chunk = 4 << 20
  /// The longest line kept whole.
  static let longestLine = 1 << 20

  private(set) var file: URL
  let match: Match
  private let regex: NSRegularExpression?
  private let groups: [String]
  private var offset: UInt64
  private var partial: [UInt8] = []
  private var encoding: Encoding?

  /// Armed now: it hears the lines written from here on; or, `fromStart`, every line of
  /// the file, for a process's own output, which it's armed with as the process starts
  /// (docs/wrapp/states-and-signals.md § "Watching a process").
  package init(file: URL, match: Match, groups: [String] = [], fromStart: Bool = false) {
    self.file = file
    self.match = match
    if case .regex(let pattern) = match {
      regex = try? NSRegularExpression(pattern: pattern)
    } else {
      regex = nil
    }
    self.groups = groups
    let size =
      (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false)))?[
        .size] as? UInt64
    offset = fromStart ? 0 : size ?? 0
  }

  package mutating func rebase(from old: URL, to new: URL) {
    file = Rebasing.path(file, from: old, to: new)
  }

  package mutating func read(now: Date, final: Bool) -> [Found] {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    // A file written again from its start is read again from its start.
    if size < offset {
      offset = 0
      partial = []
      encoding = nil
    }
    if encoding == nil {
      guard size >= 2 || final else { return [] }
      try? handle.seek(toOffset: 0)
      let head = [UInt8]((try? handle.read(upToCount: 2)) ?? Data())
      switch head {
      case [0xFF, 0xFE]: encoding = .utf16LittleEndian
      case [0xFE, 0xFF]: encoding = .utf16BigEndian
      default: encoding = .utf8
      }
      // Its byte order mark isn't text.
      if encoding != .utf8 && offset < 2 { offset = 2 }
    }
    var lines: [String] = []
    while size > offset {
      try? handle.seek(toOffset: offset)
      let data = (try? handle.read(upToCount: Self.chunk)) ?? Data()
      if data.isEmpty { break }
      offset += UInt64(data.count)
      lines += split(data, final: false)
      // A last read takes the rest; another leaves it for the next poll.
      if !final { break }
    }
    if final {
      lines += split(Data(), final: true)
      if !partial.isEmpty { lines.append(decode(partial[...])) }
      partial = []
    }
    return lines.compactMap(found)
  }

  /// The lines ended in what's been read so far, what's left kept for the next read.
  private mutating func split(_ data: Data, final: Bool) -> [String] {
    let bytes = partial + [UInt8](data)
    let encoding = encoding ?? .utf8
    let width = encoding.width
    func unit(_ index: Int) -> UInt16 {
      switch encoding {
      case .utf8: UInt16(bytes[index])
      case .utf16LittleEndian: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
      case .utf16BigEndian: UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
      }
    }
    var lines: [String] = []
    var start = 0
    var index = 0
    while index + width <= bytes.count {
      let current = unit(index)
      if current == 0x0A {
        lines.append(decode(bytes[start..<index]))
        index += width
        start = index
      } else if current == 0x0D {
        let next = index + width
        // Whether a line feed follows is known only once the next unit is read.
        if next + width > bytes.count && !final { break }
        lines.append(decode(bytes[start..<index]))
        index = next + width <= bytes.count && unit(next) == 0x0A ? next + width : next
        start = index
      } else {
        index += width
      }
      if index - start >= Self.longestLine {
        lines.append(decode(bytes[start..<index]))
        start = index
      }
    }
    partial = Array(bytes[start...])
    return lines
  }

  private func decode(_ bytes: ArraySlice<UInt8>) -> String {
    switch encoding ?? .utf8 {
    case .utf8:
      return String(decoding: bytes, as: UTF8.self)
    case .utf16LittleEndian, .utf16BigEndian:
      let little = encoding == .utf16LittleEndian
      var units: [UInt16] = []
      units.reserveCapacity(bytes.count / 2)
      var index = bytes.startIndex
      while index + 1 < bytes.endIndex {
        let (first, second) = (UInt16(bytes[index]), UInt16(bytes[index + 1]))
        units.append(little ? first | second << 8 : first << 8 | second)
        index += 2
      }
      return String(decoding: units, as: UTF16.self)
    }
  }

  private func found(_ line: String) -> Found? {
    switch match {
    case .contains(let text):
      return line.contains(text) ? [:] : nil
    case .regex:
      guard let regex,
        let result = regex.firstMatch(
          in: line, range: NSRange(line.startIndex..., in: line))
      else { return nil }
      var data: Found = [:]
      for group in groups {
        let range = result.range(withName: group)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: line) else {
          continue
        }
        data[group] = .text(String(line[swiftRange]))
      }
      return data
    }
  }
}

/// A watcher's path in one stage's tree, moved to the same path in a tree cloned from it.
enum Rebasing {
  static func path(_ url: URL, from old: URL, to new: URL) -> URL {
    // Both real paths, so a watched path and its tree agree however each was written.
    let path = Access.realPathText(url, followingLast: false)
    let base = Access.realPathText(old)
    let prefix = base.hasSuffix("/") ? base : base + "/"
    guard path.hasPrefix(prefix) else { return url }
    return new.appending(path: String(path.dropFirst(prefix.count)))
  }
}
