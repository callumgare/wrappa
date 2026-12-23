import Foundation

/// A registry value's data, by its type (docs/modules/wine/registry.md § "Editing the registry").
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
  /// Its name; nil for the key's default.
  public var name: String?
  /// Its data.
  public var data: RegistryData

  /// A value from its name and data.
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
  /// Its values, in the file's order.
  public var values: [RegistryValue]
  /// What Wine writes after a key's name (its time, in seconds), kept as read.
  public var stamp: String?
  /// Wine's `#` lines under a key (`#time=…`, `#class=…`, `#link`), kept as read.
  public var notes: [String]

  /// A key from its parts.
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
  /// A key and its values.
  case key(RegistryKey)
  /// A key deleted, by its path, with everything beneath it.
  case deleteKey(String)
}

/// A `.reg` file: Wine's own (`WINE REGISTRY Version 2`: `system.reg`, `user.reg`,
/// `userdef.reg`) or one regedit reads (`REGEDIT4`, or `Windows Registry Editor Version
/// 5.00`), read and written losslessly enough to edit: every key and value, and Wine's own
/// lines, are written back as read, though not always byte for byte
/// (docs/modules/wine/registry.md § "Editing the registry").
public struct RegistryFile: Equatable, Sendable {
  /// Which kind of `.reg` file it is.
  public enum Dialect: Equatable, Sendable {
    /// Wine's own, with what came before its first key (its root and `#arch`) kept.
    case wine(header: String)
    /// `REGEDIT4`.
    case regedit4
    /// `Windows Registry Editor Version 5.00`.
    case regedit5
  }

  /// Which kind of `.reg` file it is.
  public var dialect: Dialect
  /// Its keys, and keys deleted, in the file's order; changed only through the file's
  /// own methods, which keep its index.
  public private(set) var entries: [RegistryEntry]
  /// Each key's last entry, by its path as compared (`RegistryPath.normal`), so finding a
  /// key never reads the whole file.
  private var index: [String: Int] = [:]

  /// A file from its dialect and entries.
  public init(dialect: Dialect, entries: [RegistryEntry] = []) {
    self.dialect = dialect
    self.entries = entries
    reindex()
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
    reindex()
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

  // MARK: Keys

  /// The index of the last entry that is the key at a path, matched without case.
  func keyIndex(_ path: String) -> Int? {
    index[RegistryPath.normal(path)]
  }

  /// Indexes every key entry; a later one of the same path wins, as a lookup finds the
  /// last.
  private mutating func reindex() {
    index = [:]
    index.reserveCapacity(entries.count)
    for (position, entry) in entries.enumerated() {
      if case .key(let key) = entry { index[RegistryPath.normal(key.path)] = position }
    }
  }

  /// Adds an entry at the end.
  public mutating func append(_ entry: RegistryEntry) {
    entries.append(entry)
    if case .key(let key) = entry { index[RegistryPath.normal(key.path)] = entries.count - 1 }
  }

  /// Adds entries at the end, in order.
  public mutating func append(contentsOf more: [RegistryEntry]) {
    for entry in more { append(entry) }
  }

  /// Changes the key entry at an index; its path stays as it is.
  mutating func changeKey(at position: Int, _ change: (inout RegistryKey) -> Void) {
    guard case .key(var key) = entries[position] else { return }
    let path = key.path
    change(&key)
    key.path = path
    entries[position] = .key(key)
  }

  /// Removes every entry `matches` picks, in one pass.
  mutating func removeEntries(where matches: (RegistryEntry) -> Bool) {
    let before = entries.count
    entries.removeAll(where: matches)
    if entries.count != before { reindex() }
  }

  /// Removes every key `matches` picks, with every key beneath it, in one pass.
  mutating func removeKeys(where matches: (RegistryKey) -> Bool) {
    var doomed: Set<String> = []
    for entry in entries {
      if case .key(let key) = entry, matches(key) { doomed.insert(RegistryPath.normal(key.path)) }
    }
    guard !doomed.isEmpty else { return }
    removeEntries { entry in
      guard case .key(let key) = entry else { return false }
      return RegistryPath.isAtOrUnderAny(RegistryPath.normal(key.path), doomed)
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
    if let position = keyIndex(path) {
      changeKey(at: position, change)
    } else {
      var key = RegistryKey(
        path: path, stamp: isWine ? String(Int(Date().timeIntervalSince1970)) : nil)
      change(&key)
      append(.key(key))
    }
  }

  /// Removes a key and every key beneath it; whether any was there.
  @discardableResult
  public mutating func removeKey(_ path: String) -> Bool {
    let before = entries.count
    let ancestor = RegistryPath.normal(path)
    removeEntries { entry in
      if case .key(let key) = entry {
        return RegistryPath.isAtOrUnderNormal(RegistryPath.normal(key.path), ancestor)
      }
      return false
    }
    return entries.count != before
  }
}
