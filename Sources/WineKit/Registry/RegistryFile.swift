import Foundation

/// A registry value's data, by its type (docs/modules/wine.md § "Editing the registry").
public enum RegistryData: Equatable, Hashable, Sendable {
  /// `REG_SZ`: `"text"`.
  case string(String)
  /// `REG_EXPAND_SZ`: Wine's `str(2):"text"`.
  case expandString(String)
  /// `REG_MULTI_SZ`: Wine's `str(7):"a\0b\0"`.
  case multiString([String])
  /// `REG_DWORD`: `dword:0000000a`.
  case dword(UInt32)
  /// Any other type as bytes: `hex:` (`REG_BINARY`, 3) or `hex(<type>):`.
  case bytes(type: UInt32, [UInt8])
  /// A deletion in a `.reg` file regedit reads: `"name"=-`.
  case delete
}

/// A value in a key: its name (nil for the key's default, `@`) and its data.
public struct RegistryValue: Equatable, Hashable, Sendable {
  public var name: String?
  public var data: RegistryData

  public init(name: String?, data: RegistryData) {
    self.name = name
    self.data = data
  }

  /// Whether this is the value a name names, matched without case; `@` and nil are the
  /// default.
  func isNamed(_ other: String?) -> Bool {
    RegistryPath.sameName(name, other)
  }
}

/// A key and its values, as one of a file's entries.
public struct RegistryKey: Equatable, Sendable {
  /// The key's path: relative to the file's root in Wine's own files, from its root
  /// (`HKEY_CURRENT_USER\…`) in a file regedit reads.
  public var path: String
  public var values: [RegistryValue]
  /// What Wine writes after a key's name (its time, in seconds), kept as read.
  public var stamp: String?
  /// Wine's `#` lines under a key (`#time=…`, `#class=…`, `#link`), kept as read.
  public var notes: [String]

  public init(
    path: String, values: [RegistryValue] = [], stamp: String? = nil, notes: [String] = []
  ) {
    self.path = path
    self.values = values
    self.stamp = stamp
    self.notes = notes
  }

  /// The value a name names, matched without case.
  public func value(_ name: String?) -> RegistryValue? {
    values.last { $0.isNamed(name) }
  }

  /// Sets a value, replacing one of the same name.
  public mutating func set(_ value: RegistryValue) {
    if let index = values.firstIndex(where: { $0.isNamed(value.name) }) {
      values[index] = value
      var later = index + 1
      while later < values.count {
        if values[later].isNamed(value.name) { values.remove(at: later) } else { later += 1 }
      }
    } else {
      values.append(value)
    }
  }

  /// Removes a value; whether it was there.
  @discardableResult
  public mutating func remove(_ name: String?) -> Bool {
    let before = values.count
    values.removeAll { $0.isNamed(name) }
    return values.count != before
  }
}

/// One entry of a `.reg` file: a key with values, or, in a file regedit reads, a key
/// deleted (`[-key]`).
public enum RegistryEntry: Equatable, Sendable {
  case key(RegistryKey)
  case deleteKey(String)
}

/// A `.reg` file: Wine's own (`WINE REGISTRY Version 2`: `system.reg`, `user.reg`,
/// `userdef.reg`) or one regedit reads (`REGEDIT4`, or `Windows Registry Editor Version
/// 5.00`), read and written losslessly enough to edit: every key and value, and Wine's own
/// lines, are written back as read, though not always byte for byte
/// (docs/modules/wine.md § "Editing the registry").
public struct RegistryFile: Equatable, Sendable {
  public enum Dialect: Equatable, Sendable {
    /// Wine's own, with what came before its first key (its root and `#arch`) kept.
    case wine(header: String)
    /// `REGEDIT4`.
    case regedit4
    /// `Windows Registry Editor Version 5.00`.
    case regedit5
  }

  public var dialect: Dialect
  public var entries: [RegistryEntry]

  public init(dialect: Dialect, entries: [RegistryEntry] = []) {
    self.dialect = dialect
    self.entries = entries
  }

  /// A new, empty `REGEDIT4` file.
  public static var emptyRegedit: RegistryFile { RegistryFile(dialect: .regedit4) }

  /// A new, empty Wine file whose keys are relative to `root` (`\\Machine`).
  public static func emptyWine(root: String) -> RegistryFile {
    RegistryFile(dialect: .wine(header: ";; All keys relative to \(root)\n\n#arch=win64\n\n"))
  }

  /// Whether it's one of Wine's own files.
  public var isWine: Bool {
    if case .wine = dialect { return true }
    return false
  }

  // MARK: Reading

  /// Reads a file's bytes: UTF-8, or UTF-16 with its byte-order mark.
  public init(data: Data, name: String = ".reg file") throws {
    let text: String
    if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
      guard let decoded = String(data: data, encoding: .utf16) else {
        throw WineError("\(name) isn't UTF-16, as its byte-order mark says")
      }
      text = decoded
    } else if data.starts(with: [0xEF, 0xBB, 0xBF]) {
      text = String(decoding: data.dropFirst(3), as: UTF8.self)
    } else {
      text = String(decoding: data, as: UTF8.self)
    }
    try self.init(text: text, name: name)
  }

  /// Reads a file's text.
  public init(text: String, name: String = ".reg file") throws {
    var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
      separator: "\n", omittingEmptySubsequences: false
    ).map(String.init)
    if lines.first?.hasPrefix("\u{FEFF}") == true { lines[0].removeFirst() }
    guard let first = lines.first?.trimmingCharacters(in: .whitespaces) else {
      throw WineError("\(name) is empty")
    }
    let wine: Bool
    let wide = first == "Windows Registry Editor Version 5.00"
    switch first {
    case "WINE REGISTRY Version 2":
      wine = true
      dialect = .wine(header: "")
    case "REGEDIT4":
      wine = false
      dialect = .regedit4
    case "Windows Registry Editor Version 5.00":
      wine = false
      dialect = .regedit5
    default:
      throw WineError(
        "\(name) isn't a .reg file: its first line is neither REGEDIT4, Windows Registry Editor Version 5.00 nor WINE REGISTRY Version 2"
      )
    }
    entries = []
    var header = ""
    var current: RegistryKey?
    var index = 1
    func finish() {
      if let key = current { entries.append(.key(key)) }
      current = nil
    }
    while index < lines.count {
      var line = lines[index]
      index += 1
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("[") {
        finish()
        let (path, rest) = try RegistryText.keyLine(trimmed, wine: wine, name: name)
        if !wine && path.hasPrefix("-") {
          entries.append(.deleteKey(String(path.dropFirst())))
        } else {
          let stamp = rest.trimmingCharacters(in: .whitespaces)
          current = RegistryKey(path: path, stamp: stamp.isEmpty ? nil : stamp)
        }
        continue
      }
      if current == nil {
        if wine { header += line + "\n" }
        continue
      }
      if trimmed.isEmpty || trimmed.hasPrefix(";") { continue }
      if trimmed.hasPrefix("#") {
        current?.notes.append(trimmed)
        continue
      }
      // A value's data may go on over lines ending in a backslash.
      while line.hasSuffix("\\") && RegistryText.continues(line) && index < lines.count {
        line = String(line.dropLast()) + lines[index].trimmingCharacters(in: .whitespaces)
        index += 1
      }
      current?.values.append(
        try RegistryText.valueLine(line, wine: wine, wide: wide, name: name))
    }
    finish()
    if wine { dialect = .wine(header: header) }
  }

  /// Reads a file on disk.
  public init(contentsOf url: URL) throws {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch {
      throw WineError("\(url.lastPathComponent) couldn't be read: \(error.localizedDescription)")
    }
    try self.init(data: data, name: url.lastPathComponent)
  }

  // MARK: Writing

  /// The file's text, in its own dialect. A Version 5.00 file is written as UTF-8 text;
  /// `data` writes it as regedit writes one, UTF-16 with its byte-order mark.
  public var text: String {
    var out: String
    let wine: Bool
    let wide = dialect == .regedit5
    switch dialect {
    case .wine(let header):
      wine = true
      out = "WINE REGISTRY Version 2\n" + header
      if !header.isEmpty && !header.hasSuffix("\n\n") { out += "\n" }
    case .regedit4:
      wine = false
      out = "REGEDIT4\n\n"
    case .regedit5:
      wine = false
      out = "Windows Registry Editor Version 5.00\n\n"
    }
    for entry in entries {
      switch entry {
      case .deleteKey(let path):
        out += "[-\(path)]\n\n"
      case .key(let key):
        out += "[\(wine ? RegistryText.escape(key.path) : key.path)]"
        if let stamp = key.stamp { out += " \(stamp)" }
        out += "\n"
        for note in key.notes { out += note + "\n" }
        for value in key.values {
          out += RegistryText.valueText(value, wine: wine, wide: wide) + "\n"
        }
        out += "\n"
      }
    }
    return out
  }

  /// The file's bytes: UTF-16 with its byte-order mark for Version 5.00, UTF-8 otherwise.
  public var data: Data {
    if dialect == .regedit5 {
      var data = Data([0xFF, 0xFE])
      data.append(
        text.replacingOccurrences(of: "\n", with: "\r\n").data(using: .utf16LittleEndian)!)
      return data
    }
    return Data(text.utf8)
  }

  /// Writes the file whole: to a temporary file beside it, renamed over it.
  public func write(to url: URL) throws {
    let temporary = url.deletingLastPathComponent()
      .appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
    try data.write(to: temporary)
    do {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    } catch {
      if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
        try FileManager.default.moveItem(at: temporary, to: url)
      } else {
        try? FileManager.default.removeItem(at: temporary)
        throw error
      }
    }
  }

  // MARK: Keys

  /// The index of the last entry that is the key at a path, matched without case.
  func keyIndex(_ path: String) -> Int? {
    entries.lastIndex { entry in
      if case .key(let key) = entry { return RegistryPath.same(key.path, path) }
      return false
    }
  }

  /// The key at a path, if the file has it.
  public func key(_ path: String) -> RegistryKey? {
    keyIndex(path).flatMap { index in
      if case .key(let key) = entries[index] { return key }
      return nil
    }
  }

  /// Every key with values, in order.
  public var keys: [RegistryKey] {
    entries.compactMap { entry in
      if case .key(let key) = entry { return key }
      return nil
    }
  }

  /// Changes the key at a path, making it (at the end) when it isn't there.
  public mutating func withKey(_ path: String, _ change: (inout RegistryKey) -> Void) {
    if let index = keyIndex(path), case .key(var key) = entries[index] {
      change(&key)
      entries[index] = .key(key)
    } else {
      var key = RegistryKey(
        path: path, stamp: isWine ? String(Int(Date().timeIntervalSince1970)) : nil)
      change(&key)
      entries.append(.key(key))
    }
  }

  /// Removes a key and every key beneath it; whether any was there.
  @discardableResult
  public mutating func removeKey(_ path: String) -> Bool {
    let before = entries.count
    entries.removeAll { entry in
      if case .key(let key) = entry { return RegistryPath.isAtOrUnder(key.path, path) }
      return false
    }
    return entries.count != before
  }
}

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
    let path = normal(path)
    let ancestor = normal(ancestor)
    return path == ancestor || path.hasPrefix(ancestor + "\\")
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
      var digits = ""
      var at = index + 2
      while at < characters.count, digits.count < 4, characters[at].isHexDigit {
        digits.append(characters[at])
        at += 1
      }
      if let value = UInt32(digits, radix: 16), let scalar = Unicode.Scalar(value) {
        return (String(Character(scalar)), at - index)
      }
      return ("x", 2)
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
        if scalar.value < 0x20 || scalar.value > 0x7E {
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
