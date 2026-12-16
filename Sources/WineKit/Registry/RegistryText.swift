import Foundation

/// Paths and names in the registry, matched without case.
enum RegistryPath {
  static func same(_ one: String, _ other: String) -> Bool {
    normal(one) == normal(other)
  }

  /// A path as it's compared: lower-cased, with no `\` at either end.
  static func normal(_ path: String) -> String {
    var path = path.lowercased()
    while path.hasSuffix("\\") { path.removeLast() }
    while path.hasPrefix("\\") { path.removeFirst() }
    return path
  }

  /// Whether a path is another or beneath it.
  static func isAtOrUnder(_ path: String, _ ancestor: String) -> Bool {
    isAtOrUnderNormal(normal(path), normal(ancestor))
  }

  /// `isAtOrUnder` for paths already normal.
  static func isAtOrUnderNormal(_ path: String, _ ancestor: String) -> Bool {
    guard path.utf8.starts(with: ancestor.utf8) else { return false }
    let rest = path.utf8.dropFirst(ancestor.utf8.count)
    return rest.isEmpty || rest.first == UInt8(ascii: "\\")
  }

  /// Whether a normal path is one of a set of normal paths, or beneath one: it and each of
  /// its ancestors looked up.
  static func isAtOrUnderAny(_ path: String, _ others: Set<String>) -> Bool {
    others.contains(path) || ancestors(of: path).contains { others.contains($0) }
  }

  /// The keys above a path, nearest first, not the path itself.
  static func ancestors(of path: String) -> [String] {
    var result: [String] = []
    var end = path.endIndex
    while let slash = path[..<end].lastIndex(of: "\\") {
      result.append(String(path[..<slash]))
      end = slash
    }
    return result
  }

  /// Whether two value names are the same: without case, `@` and nil being the default.
  static func sameName(_ one: String?, _ other: String?) -> Bool {
    let one = one == "@" ? nil : one
    let other = other == "@" ? nil : other
    return one?.lowercased() == other?.lowercased()
  }
}

/// How `.reg` files write keys, names and data.
enum RegistryText {
  /// Whether a value line ending in `\` goes on to the next: only hex data does, outside a
  /// quoted string.
  static func continues(_ line: String) -> Bool {
    guard let equals = valueSeparator(in: line) else { return false }
    let data = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
    return data.hasPrefix("hex")
  }

  /// A key's line: its path (unescaped in Wine's files) and what follows `]`.
  static func keyLine(_ line: String, wine: Bool, name: String) throws -> (String, String) {
    var characters = Array(line.dropFirst())
    var path = ""
    var index = 0
    var closed = false
    while index < characters.count {
      let character = characters[index]
      if wine && character == "\\" && index + 1 < characters.count {
        let (unescaped, used) = unescape(characters, at: index)
        path += unescaped
        index += used
        continue
      }
      if character == "]" {
        closed = true
        index += 1
        break
      }
      path.append(character)
      index += 1
    }
    guard closed else { throw WineError("\(name) has a key with no closing ]: \(line)") }
    characters = Array(characters[index...])
    return (path, String(characters))
  }

  /// Where a value line's `=` is: after its quoted name, or its `@`.
  static func valueSeparator(in line: String) -> String.Index? {
    let trimmed = line.drop { $0 == " " || $0 == "\t" }
    if trimmed.hasPrefix("@") {
      return line[trimmed.startIndex...].firstIndex(of: "=")
    }
    guard trimmed.hasPrefix("\"") else { return nil }
    var index = line.index(after: trimmed.startIndex)
    while index < line.endIndex {
      let character = line[index]
      if character == "\\" {
        index = line.index(after: index)
        if index < line.endIndex { index = line.index(after: index) }
        continue
      }
      if character == "\"" {
        return line[line.index(after: index)...].firstIndex(of: "=")
      }
      index = line.index(after: index)
    }
    return nil
  }

  /// A value's line: `"name"=data` or `@=data`.
  static func valueLine(_ line: String, wine: Bool, wide: Bool, name: String) throws
    -> RegistryValue
  {
    guard let equals = valueSeparator(in: line) else {
      throw WineError("\(name) has a line that isn't a value: \(line)")
    }
    let nameText = line[..<equals].trimmingCharacters(in: .whitespaces)
    let valueName: String?
    if nameText == "@" {
      valueName = nil
    } else {
      valueName = try quoted(String(nameText.dropFirst()), wine: wine, line: line, name: name).0
    }
    let dataText = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
    return RegistryValue(
      name: valueName, data: try data(dataText, wine: wine, wide: wide, line: line, name: name))
  }

  /// A value's data as a file writes it.
  static func data(_ text: String, wine: Bool, wide: Bool, line: String, name: String) throws
    -> RegistryData
  {
    if text == "-" && !wine { return .delete }
    if text.hasPrefix("\"") {
      return .string(try quoted(String(text.dropFirst()), wine: wine, line: line, name: name).0)
    }
    if wine && text.hasPrefix("str(") {
      guard let close = text.firstIndex(of: ")"),
        let type = UInt32(text[text.index(text.startIndex, offsetBy: 4)..<close], radix: 16),
        text[text.index(after: close)...].hasPrefix(":\"")
      else { throw WineError("\(name) has data it can't read: \(line)") }
      let body = String(text[text.index(close, offsetBy: 3)...])
      let string = try quoted(body, wine: true, line: line, name: name).0
      switch type {
      case 2: return .expandString(string)
      case 7:
        var parts = string.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        while parts.last == "" { parts.removeLast() }
        return .multiString(parts)
      case 1: return .string(string)
      default:
        return .bytes(
          type: type, Array(string.utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
      }
    }
    let lower = text.lowercased()
    if lower.hasPrefix("dword:") {
      guard let value = UInt32(text.dropFirst(6), radix: 16) else {
        throw WineError("\(name) has a dword it can't read: \(line)")
      }
      return .dword(value)
    }
    if lower.hasPrefix("hex") {
      let (type, bytes) = try hex(text, line: line, name: name)
      if !wine && (type == 2 || type == 7) {
        let string = decodeText(bytes, wide: wide)
        if type == 2 { return .expandString(string) }
        var parts = string.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        while parts.last == "" { parts.removeLast() }
        return .multiString(parts)
      }
      return .bytes(type: type, bytes)
    }
    throw WineError("\(name) has data it can't read: \(line)")
  }

  /// `hex:01,02` or `hex(<type>):01,02`: its type (3 for `hex:`) and bytes.
  static func hex(_ text: String, line: String, name: String) throws -> (UInt32, [UInt8]) {
    var type: UInt32 = 3
    var rest = Substring(text.dropFirst(3))
    if rest.hasPrefix("(") {
      guard let close = rest.firstIndex(of: ")"),
        let parsed = UInt32(rest[rest.index(after: rest.startIndex)..<close], radix: 16)
      else { throw WineError("\(name) has hex data it can't read: \(line)") }
      type = parsed
      rest = rest[rest.index(after: close)...]
    }
    guard rest.hasPrefix(":") else {
      throw WineError("\(name) has hex data it can't read: \(line)")
    }
    let bytes = try rest.dropFirst().split(separator: ",").map { part -> UInt8 in
      let trimmed = part.trimmingCharacters(in: .whitespaces)
      guard let byte = UInt8(trimmed, radix: 16) else {
        throw WineError("\(name) has hex data it can't read: \(line)")
      }
      return byte
    }
    return (type, bytes)
  }

  /// Text from `hex(2):`/`hex(7):` bytes, its final NUL dropped: UTF-16 little-endian in
  /// a Version 5.00 file (`wide`), and single bytes, read as UTF-8, in a `REGEDIT4` one.
  static func decodeText(_ bytes: [UInt8], wide: Bool) -> String {
    guard wide else {
      var bytes = bytes
      while bytes.last == 0 { bytes.removeLast() }
      return String(decoding: bytes, as: UTF8.self)
    }
    var units: [UInt16] = []
    var index = 0
    while index + 1 < bytes.count {
      units.append(UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)
      index += 2
    }
    while units.last == 0 { units.removeLast() }
    return String(decoding: units, as: UTF16.self)
  }

  /// A quoted string's contents up to its closing quote, from just after the opening one:
  /// the text, and what came after it.
  static func quoted(_ text: String, wine: Bool, line: String, name: String) throws -> (
    String, String
  ) {
    let characters = Array(text)
    var out = ""
    var index = 0
    while index < characters.count {
      let character = characters[index]
      if character == "\\" && index + 1 < characters.count {
        if wine {
          let (unescaped, used) = unescape(characters, at: index)
          out += unescaped
          index += used
        } else {
          out.append(characters[index + 1])
          index += 2
        }
        continue
      }
      if character == "\"" {
        return (out, String(characters[(index + 1)...]))
      }
      out.append(character)
      index += 1
    }
    throw WineError("\(name) has a string with no closing quote: \(line)")
  }

  /// One escape in Wine's files, at a backslash: what it stands for, and how many
  /// characters it took.
  static func unescape(_ characters: [Character], at index: Int) -> (String, Int) {
    let next = characters[index + 1]
    let simple: [Character: String] = [
      "a": "\u{07}", "b": "\u{08}", "e": "\u{1B}", "f": "\u{0C}", "n": "\n", "r": "\r",
      "t": "\t", "v": "\u{0B}",
    ]
    if let replacement = simple[next] { return (replacement, 2) }
    if next == "x" {
      guard let (value, at) = hexUnit(characters, at: index) else { return ("x", 2) }
      if (0xD800..<0xDC00).contains(value), let (low, end) = hexUnit(characters, at: at),
        (0xDC00..<0xE000).contains(low),
        let scalar = Unicode.Scalar(0x10000 + ((value - 0xD800) << 10) + (low - 0xDC00))
      {
        // A surrogate pair, as Wine writes a character beyond the Basic Multilingual
        // Plane: one character.
        return (String(Character(scalar)), end - index)
      }
      if let scalar = Unicode.Scalar(value) { return (String(Character(scalar)), at - index) }
      // A lone surrogate, which no Swift string holds: kept as a stand-in that's written
      // back as it was read.
      return (String(Character(loneSurrogate(value))), at - index)
    }
    if ("0"..."7").contains(next) {
      var digits = ""
      var at = index + 1
      while at < characters.count, digits.count < 3, ("0"..."7").contains(characters[at]) {
        digits.append(characters[at])
        at += 1
      }
      if let value = UInt32(digits, radix: 8), let scalar = Unicode.Scalar(value) {
        return (String(Character(scalar)), at - index)
      }
    }
    return (String(next), 2)
  }

  /// `\x` and up to four hex digits at a backslash: the code unit, and where it ends.
  static func hexUnit(_ characters: [Character], at index: Int) -> (UInt32, Int)? {
    guard index + 1 < characters.count, characters[index] == "\\", characters[index + 1] == "x"
    else { return nil }
    var digits = ""
    var at = index + 2
    while at < characters.count, digits.count < 4, characters[at].isHexDigit {
      digits.append(characters[at])
      at += 1
    }
    guard let value = UInt32(digits, radix: 16) else { return nil }
    return (value, at)
  }

  /// Where lone surrogates (`\xd800` to `\xdfff` with no partner) are kept while read:
  /// the last 2,048 code points of Supplementary Private Use Area-B, so each is written
  /// back as it was read.
  static let loneSurrogates: ClosedRange<UInt32> = 0x10F800...0x10FFFF

  static func loneSurrogate(_ unit: UInt32) -> Unicode.Scalar {
    Unicode.Scalar(loneSurrogates.lowerBound + (unit - 0xD800)) ?? "?"
  }

  /// Text escaped as Wine writes it: `\\`, `\"`, and anything outside printable ASCII as
  /// `\x` and four hex digits, which Wine reads back whatever follows.
  static func escape(_ text: String) -> String {
    var out = ""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\\": out += "\\\\"
      case "\"": out += "\\\""
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      default:
        if loneSurrogates.contains(scalar.value) {
          out += String(format: "\\x%04x", scalar.value - loneSurrogates.lowerBound + 0xD800)
        } else if scalar.value < 0x20 || scalar.value > 0x7E {
          if scalar.value > 0xFFFF {
            for unit in String(scalar).utf16 { out += String(format: "\\x%04x", unit) }
          } else {
            out += String(format: "\\x%04x", scalar.value)
          }
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    return out
  }

  /// Text escaped as regedit writes it: `\\` and `\"` alone.
  static func escapeRegedit(_ text: String) -> String {
    text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
  }

  /// A value's line.
  static func valueText(_ value: RegistryValue, wine: Bool, wide: Bool = false) -> String {
    let escape = wine ? escape : escapeRegedit
    let name = value.name.map { "\"\(escape($0))\"" } ?? "@"
    return "\(name)=\(dataText(value.data, wine: wine, wide: wide))"
  }

  static func dataText(_ data: RegistryData, wine: Bool, wide: Bool = false) -> String {
    let escape = wine ? escape : escapeRegedit
    switch data {
    case .string(let text): return "\"\(escape(text))\""
    case .dword(let value): return String(format: "dword:%08x", value)
    case .delete: return "-"
    case .bytes(let type, let bytes):
      let list = bytes.map { String(format: "%02x", $0) }.joined(separator: ",")
      return (type == 3 ? "hex:" : String(format: "hex(%x):", type)) + list
    case .expandString(let text):
      if wine { return "str(2):\"\(escape(text))\"" }
      return dataText(.bytes(type: 2, textBytes(text, wide: wide)), wine: false)
    case .multiString(let parts):
      if wine { return "str(7):\"\(escape(parts.map { $0 + "\0" }.joined()))\"" }
      return dataText(
        .bytes(type: 7, textBytes(parts.map { $0 + "\0" }.joined(), wide: wide)), wine: false)
    }
  }

  /// Text as `hex(2):` holds it, with a final NUL: UTF-16 little-endian bytes in a
  /// Version 5.00 file, UTF-8 in a `REGEDIT4` one.
  static func textBytes(_ text: String, wide: Bool) -> [UInt8] {
    guard wide else { return Array(text.utf8) + [0] }
    return (Array(text.utf16) + [0]).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
  }
}
