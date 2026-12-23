import Foundation
import WrappaExtensionKit

/// One `--ini=<section>.<key>=<value>`: split at the first `.` and the first `=` after it
/// (docs/wrapp/instructions/edit.md § "EDIT"). An empty section is the keys above the
/// first section.
package struct IniSetting: Sendable, Hashable, CustomStringConvertible {
  package var section: String
  package var key: String
  package var value: String

  package init(section: String, key: String, value: String) {
    self.section = section
    self.key = key
    self.value = value
  }

  /// The setting an option's value gives, or nil when it has no `.` or no `=` after it,
  /// or no key.
  package init?(_ option: String) {
    guard let dot = option.firstIndex(of: ".") else { return nil }
    let rest = option[option.index(after: dot)...]
    guard let equals = rest.firstIndex(of: "=") else { return nil }
    let key = String(rest[..<equals]).trimmingCharacters(in: .whitespaces)
    guard !key.isEmpty else { return nil }
    section = String(option[..<dot]).trimmingCharacters(in: .whitespaces)
    self.key = key
    value = String(rest[rest.index(after: equals)...])
  }

  /// As the option names it: `Video.Width`, or `.language` above every section.
  package var description: String { "\(section).\(key)" }
}

/// `EDIT --ini`'s editor: changes settings in one `.ini`, keeping everything else as it
/// was, its line endings and its encoding (docs/wrapp/instructions/edit.md § "EDIT").
///
/// It works on bytes: a file is read as lines of UTF-8 (UTF-16 is converted, and back
/// again), or, in another encoding, as the bytes they are, matching ASCII case only.
package enum IniEditor {
  /// A file's encoding, as it's kept.
  package enum Encoding: Equatable, Sendable {
    /// UTF-8, with its byte-order mark or without.
    case utf8(mark: Bool)
    case utf16LittleEndian
    case utf16BigEndian
    /// Not UTF-8 and no UTF-16 mark: edited byte for byte, a leading UTF-8 mark kept.
    case bytes(mark: Bool)

    /// The encoding of a file's bytes: a UTF-16 mark, or valid UTF-8, or neither. A
    /// UTF-32 mark, a UTF-16 file of an odd length, and NUL bytes without a UTF-16 mark
    /// (UTF-16 without one?) are refused: none is text it can edit.
    package static func of(_ data: [UInt8]) throws -> Encoding {
      if data.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xFE, 0xFF])
      {
        throw Refusal("it's UTF-32, which --ini doesn't edit")
      }
      let marks: [([UInt8], Encoding)] = [
        ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian),
      ]
      for (mark, encoding) in marks where data.starts(with: mark) {
        guard data.count % 2 == 0 else {
          throw Refusal("it has a UTF-16 byte-order mark, but an odd number of bytes")
        }
        return encoding
      }
      if data.contains(0) {
        throw Refusal(
          "it isn't text wrappa can edit: it holds NUL bytes (UTF-16 without a byte-order mark?)")
      }
      let mark = data.starts(with: [0xEF, 0xBB, 0xBF])
      if String(validating: data.dropFirst(mark ? 3 : 0), as: UTF8.self) != nil {
        return .utf8(mark: mark)
      }
      return .bytes(mark: mark)
    }

    var isBytes: Bool {
      if case .bytes = self { return true }
      return false
    }
  }

  /// A file's bytes with the settings changed or added. With `keysMustExist`, every
  /// setting must already be there, or it fails naming those that aren't.
  package static func edit(_ data: [UInt8], settings: [IniSetting], keysMustExist: Bool)
    throws -> [UInt8]
  {
    let encoding = try Encoding.of(data)
    // A line break in a setting would make lines of its own (a `${…}` can hold one).
    for setting in settings
    where "\(setting.section)\(setting.key)\(setting.value)".contains(where: \.isNewline) {
      throw Refusal("--ini=\(setting)=…: it holds a line break, which a setting can't")
    }
    var file = IniFile(try text(of: data, encoding), asciiOnly: encoding.isBytes)
    if keysMustExist {
      let missing = settings.filter { !file.has($0) }
      if !missing.isEmpty {
        throw Refusal(
          "--keys-must-exist: \(missing.map(\.description).joined(separator: ", ")) "
            + "\(missing.count == 1 ? "isn't" : "aren't") in the file")
      }
    }
    if encoding.isBytes {
      // docs/wrapp/instructions/edit.md § "EDIT" - a value that isn't ASCII fails the step
      // for a file edited byte for byte; so does a section or key it would add.
      for setting in settings {
        if !setting.value.utf8.allSatisfy({ $0 < 0x80 }) {
          throw Refusal(
            "--ini=\(setting)=\(setting.value): the value isn't ASCII, and the file is "
              + "neither UTF-8 nor UTF-16, so the bytes to write it in can't be known")
        }
        if !file.has(setting) && !"\(setting.section)\(setting.key)".utf8.allSatisfy({ $0 < 0x80 })
        {
          throw Refusal(
            "--ini=\(setting)=\(setting.value): the section or key isn't ASCII, and the file "
              + "is neither UTF-8 nor UTF-16, so the bytes to write it in can't be known")
        }
      }
    }
    for setting in settings {
      file.set(setting)
    }
    return try bytes(of: file.bytes, encoding)
  }

  /// The file's lines as UTF-8, or its own bytes in another encoding, without a mark.
  private static func text(of data: [UInt8], _ encoding: Encoding) throws -> [UInt8] {
    switch encoding {
    case .utf8(let mark), .bytes(let mark): return Array(data.dropFirst(mark ? 3 : 0))
    case .utf16LittleEndian, .utf16BigEndian:
      let foundation: String.Encoding =
        encoding == .utf16LittleEndian ? .utf16LittleEndian : .utf16BigEndian
      guard let text = String(bytes: data.dropFirst(2), encoding: foundation) else {
        throw Refusal("it has a UTF-16 byte-order mark, but isn't valid UTF-16")
      }
      return Array(text.utf8)
    }
  }

  /// Lines back in the file's encoding, its mark kept.
  private static func bytes(of text: [UInt8], _ encoding: Encoding) throws -> [UInt8] {
    switch encoding {
    case .utf8(let mark), .bytes(let mark): return (mark ? [0xEF, 0xBB, 0xBF] : []) + text
    case .utf16LittleEndian, .utf16BigEndian:
      let little = encoding == .utf16LittleEndian
      var out: [UInt8] = little ? [0xFF, 0xFE] : [0xFE, 0xFF]
      for unit in String(decoding: text, as: UTF8.self).utf16 {
        let (high, low) = (UInt8(unit >> 8), UInt8(unit & 0xFF))
        out += little ? [low, high] : [high, low]
      }
      return out
    }
  }
}

/// An `.ini`'s lines, each its content and its own line ending, read in the common
/// dialect (docs/wrapp/instructions/edit.md § "EDIT").
struct IniFile {
  struct Line {
    var content: [UInt8]
    /// `\r\n`, `\n`, `\r`, or nothing for a last line with none.
    var ending: [UInt8]
  }

  /// What a line is.
  enum Kind: Equatable {
    case blank, comment, other
    case section(name: [UInt8])
    case setting(key: [UInt8], indent: [UInt8])
  }

  var lines: [Line]
  /// Whether case is matched for ASCII letters only, as for a file in an encoding that
  /// isn't known.
  let asciiOnly: Bool
  /// The ending lines it adds take: the file's first, or `\n` for a file with none.
  let newline: [UInt8]

  init(_ text: [UInt8], asciiOnly: Bool) {
    self.asciiOnly = asciiOnly
    var lines: [Line] = []
    var start = 0
    var index = 0
    while index < text.count {
      // A lone `\r` ends a line too, as an old Mac file's do.
      guard text[index] == 0x0A || text[index] == 0x0D else {
        index += 1
        continue
      }
      let pair = text[index] == 0x0D && index + 1 < text.count && text[index + 1] == 0x0A
      let end = pair ? index + 2 : index + 1
      lines.append(Line(content: Array(text[start..<index]), ending: Array(text[index..<end])))
      start = end
      index = end
    }
    if start < text.count {
      lines.append(Line(content: Array(text[start...]), ending: []))
    }
    self.lines = lines
    newline = lines.first { !$0.ending.isEmpty }?.ending ?? [0x0A]
  }

  var bytes: [UInt8] { lines.flatMap { $0.content + $0.ending } }

  static func kind(of content: [UInt8]) -> Kind {
    let trimmed = trim(content)
    guard let first = trimmed.first else { return .blank }
    if first == UInt8(ascii: ";") || first == UInt8(ascii: "#") { return .comment }
    // A header starts with `[` and has a `]`: its name ends at the first, and what
    // follows (`[Video] ; display`) is ignored.
    if first == UInt8(ascii: "["), let close = trimmed.firstIndex(of: UInt8(ascii: "]")) {
      return .section(name: trim(Array(trimmed[1..<close])))
    }
    guard let equals = content.firstIndex(of: UInt8(ascii: "=")) else { return .other }
    let indent = Array(content.prefix { $0 == 0x20 || $0 == 0x09 })
    return .setting(key: trim(Array(content[..<equals])), indent: indent)
  }

  static func trim(_ bytes: [UInt8]) -> [UInt8] {
    let space: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x09 }
    guard let first = bytes.firstIndex(where: { !space($0) }),
      let last = bytes.lastIndex(where: { !space($0) })
    else { return [] }
    return Array(bytes[first...last])
  }

  /// One section's lines: its header's index (nil for the keys above every section) and
  /// the lines after it, up to the next section.
  struct Region {
    var name: [UInt8]
    var header: Int?
    var lines: Range<Int>
  }

  var regions: [Region] {
    var regions = [Region(name: [], header: nil, lines: 0..<lines.count)]
    for (index, line) in lines.enumerated() {
      guard case .section(let name) = Self.kind(of: line.content) else { continue }
      regions[regions.count - 1].lines = regions[regions.count - 1].lines.lowerBound..<index
      regions.append(Region(name: name, header: index, lines: (index + 1)..<lines.count))
    }
    return regions
  }

  /// Whether two names match, ignoring case: as Windows reads an `.ini`, or for ASCII
  /// letters only.
  func matches(_ name: [UInt8], _ wanted: String) -> Bool {
    if asciiOnly {
      let lower: (UInt8) -> UInt8 = { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
      return name.map(lower) == Array(wanted.utf8).map(lower)
    }
    return String(decoding: name, as: UTF8.self).lowercased() == wanted.lowercased()
  }

  /// The lines of a region holding a key.
  func settings(of region: Region, key: String) -> [Int] {
    region.lines.filter {
      if case .setting(let found, _) = Self.kind(of: lines[$0].content) {
        return matches(found, key)
      }
      return false
    }
  }

  func matching(_ section: String) -> [Region] {
    regions.filter {
      $0.header == nil ? section.isEmpty : !section.isEmpty && matches($0.name, section)
    }
  }

  func has(_ setting: IniSetting) -> Bool {
    matching(setting.section).contains { !settings(of: $0, key: setting.key).isEmpty }
  }

  /// Changes every line holding the setting, the key as the line had it and its indent
  /// kept; or adds it at the end of the last section matching; or adds the section at
  /// the file's end.
  mutating func set(_ setting: IniSetting) {
    let regions = matching(setting.section)
    var changed = false
    for region in regions {
      for index in settings(of: region, key: setting.key) {
        guard case .setting(let key, let indent) = Self.kind(of: lines[index].content) else {
          continue
        }
        lines[index].content = indent + key + [UInt8(ascii: "=")] + Array(setting.value.utf8)
        changed = true
      }
    }
    if changed { return }
    let added = Array("\(setting.key)=\(setting.value)".utf8)
    guard let region = regions.last else {
      endLastLine()
      lines.append(Line(content: Array("[\(setting.section)]".utf8), ending: newline))
      lines.append(Line(content: added, ending: newline))
      return
    }
    let at = insertionPoint(in: region)
    if at == lines.count { endLastLine() }
    lines.insert(Line(content: added, ending: newline), at: at)
  }

  /// Where a setting a section hasn't got goes: after its last setting, before the
  /// blank lines and comments that end it; after its header when it has none. Above
  /// every section, with none there, after what's there but the blank lines ending it.
  func insertionPoint(in region: Region) -> Int {
    let kinds = region.lines.map { (index: $0, kind: Self.kind(of: lines[$0].content)) }
    if let last = kinds.last(where: {
      if case .setting = $0.kind { return true }
      return false
    }) {
      return last.index + 1
    }
    if let header = region.header { return header + 1 }
    if let last = kinds.last(where: { $0.kind != .blank }) { return last.index + 1 }
    return region.lines.lowerBound
  }

  /// Gives the last line an ending before lines are added after it.
  mutating func endLastLine() {
    if let last = lines.indices.last, lines[last].ending.isEmpty {
      lines[last].ending = newline
    }
  }
}
