import Foundation

/// The registry's roots and the prefix's file each is in
/// (docs/modules/wine/registry.md § "Editing the registry").
public enum RegistryRoot: String, CaseIterable, Codable, Sendable {
  /// `HKLM`, in `system.reg`.
  case machine = "HKLM"
  /// `HKCU`, in `user.reg`.
  case user = "HKCU"
  /// `HKU\.Default`, in `userdef.reg`.
  case defaultUser = "HKU\\.Default"

  /// The file in the prefix that holds the root's keys.
  public var fileName: String {
    switch self {
    case .machine: "system.reg"
    case .user: "user.reg"
    case .defaultUser: "userdef.reg"
    }
  }

  /// What Wine writes its keys relative to, in its file's header.
  var wineRoot: String {
    switch self {
    case .machine: "\\\\Machine"
    case .user: "\\\\User\\\\S-1-5-21-0-0-0-1000"
    case .defaultUser: "\\\\User\\\\.Default"
    }
  }

  /// The root's name in a file regedit reads.
  public var regeditName: String {
    switch self {
    case .machine: "HKEY_LOCAL_MACHINE"
    case .user: "HKEY_CURRENT_USER"
    case .defaultUser: "HKEY_USERS\\.Default"
    }
  }

  /// The root a file of the prefix's holds.
  public static func of(fileName: String) -> RegistryRoot? {
    allCases.first { $0.fileName == fileName }
  }

  /// A full path split into its root and the path beneath it, `HKCR` being
  /// `HKLM\Software\Classes`. Nil for a root that isn't one of these.
  public static func split(_ path: String) -> (RegistryRoot, String)? {
    var parts = path.split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
    guard let first = parts.first?.uppercased() else { return nil }
    parts.removeFirst()
    let root: RegistryRoot
    switch first {
    case "HKLM", "HKEY_LOCAL_MACHINE": root = .machine
    case "HKCU", "HKEY_CURRENT_USER": root = .user
    case "HKCR", "HKEY_CLASSES_ROOT":
      return (.machine, (["Software", "Classes"] + parts).joined(separator: "\\"))
    case "HKU", "HKEY_USERS":
      guard parts.first?.lowercased() == ".default" else { return nil }
      parts.removeFirst()
      root = .defaultUser
    default:
      return nil
    }
    return (root, parts.joined(separator: "\\"))
  }

  /// A path beneath the root written in full, as the module writes one (`HKCU\Software`).
  public func full(_ path: String) -> String {
    path.isEmpty ? rawValue : "\(rawValue)\\\(path)"
  }
}

/// One of the prefix's files, by root, read or new.
public struct PrefixRegistry: Sendable {
  /// The files by root; a root whose file isn't there has none until it's written to.
  public var files: [RegistryRoot: RegistryFile]

  /// The files given, by root.
  public init(files: [RegistryRoot: RegistryFile] = [:]) {
    self.files = files
  }

  /// Reads a prefix's `system.reg`, `user.reg` and `userdef.reg`, those that are there.
  public init(prefix: URL) throws {
    files = [:]
    for root in RegistryRoot.allCases {
      let url = prefix.appending(path: root.fileName)
      if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
        files[root] = try RegistryFile(contentsOf: url)
      }
    }
  }

  /// Writes the files back into a prefix, only those given in `roots` (every one, by
  /// default).
  public func write(to prefix: URL, roots: Set<RegistryRoot>? = nil) throws {
    for (root, file) in files where roots?.contains(root) ?? true {
      try file.write(to: prefix.appending(path: root.fileName))
    }
  }

  /// The file a root's keys are in, made when it isn't there. It's taken out of `files`
  /// while it's changed, so the change is made in place, never to a copy of it.
  mutating func file(_ root: RegistryRoot, _ change: (inout RegistryFile) throws -> Void) rethrows {
    var file = files.removeValue(forKey: root) ?? .emptyWine(root: root.wineRoot)
    defer { files[root] = file }
    try change(&file)
  }

  /// Changes a root's file in place, when it's there.
  mutating func existingFile(_ root: RegistryRoot, _ change: (inout RegistryFile) -> Void) {
    guard var file = files.removeValue(forKey: root) else { return }
    change(&file)
    files[root] = file
  }

  /// A key, by its full path.
  public func key(_ path: String) -> RegistryKey? {
    guard let (root, rest) = RegistryRoot.split(path) else { return nil }
    return files[root]?.key(rest)
  }

  /// A value, by its key's full path and its name.
  public func value(_ path: String, _ name: String?) -> RegistryData? {
    key(path)?.value(name)?.data
  }

  /// Every key with its values, by full path, in each root's order.
  public var allKeys: [(path: String, key: RegistryKey)] {
    RegistryRoot.allCases.flatMap { root in
      (files[root]?.keys ?? []).map { (root.full($0.path), $0) }
    }
  }

  // MARK: Editing

  /// The root of a full path, or the failure naming it.
  static func root(of path: String) throws -> (RegistryRoot, String) {
    guard let split = RegistryRoot.split(path) else {
      let first = path.split(separator: "\\").first.map(String.init) ?? path
      throw WineError(
        "\(first) isn't a root of the prefix's registry: a key starts with HKCU, HKLM, HKU\\.Default or HKCR"
      )
    }
    return split
  }

  /// Sets a value, making its key when it isn't there.
  public mutating func set(_ path: String, _ name: String?, _ data: RegistryData) throws {
    let (root, rest) = try Self.root(of: path)
    file(root) { file in
      file.withKey(rest) { $0.set(RegistryValue(name: name, data: data)) }
    }
  }

  /// Makes a key when it isn't there.
  public mutating func makeKey(_ path: String) throws {
    let (root, rest) = try Self.root(of: path)
    file(root) { file in file.withKey(rest) { _ in } }
  }

  /// Removes a value; nothing when it isn't there.
  public mutating func removeValue(_ path: String, _ name: String?) throws {
    let (root, rest) = try Self.root(of: path)
    existingFile(root) { file in
      guard let index = file.keyIndex(rest) else { return }
      file.changeKey(at: index) { $0.remove(name) }
    }
  }

  /// Removes a key and everything beneath it; nothing when it isn't there.
  public mutating func removeKey(_ path: String) throws {
    let (root, rest) = try Self.root(of: path)
    existingFile(root) { $0.removeKey(rest) }
  }

  /// Removes values, the keys staying: `pick` is asked once a key, by its full path, and
  /// gives what picks the key's values to remove, or nil to leave them all.
  public mutating func removeValues(
    inKeys pick: (String) -> ((RegistryValue) -> Bool)?
  ) {
    for root in RegistryRoot.allCases {
      existingFile(root) { file in
        for position in file.entries.indices {
          guard case .key(let key) = file.entries[position], !key.values.isEmpty,
            let matches = pick(root.full(key.path))
          else { continue }
          file.changeKey(at: position) { $0.values.removeAll(where: matches) }
        }
      }
    }
  }

  /// Removes the keys at these paths (`normalFullPath`'s), in one pass a file, and only
  /// them: not what's beneath one.
  mutating func removeKeys(exactly normals: Set<String>) {
    guard !normals.isEmpty else { return }
    for root in RegistryRoot.allCases {
      existingFile(root) { file in
        file.removeEntries { entry in
          guard case .key(let key) = entry else { return false }
          return normals.contains(normalFullPath(root.full(key.path)))
        }
      }
    }
  }

  /// Removes every key `matches` picks, by its full path, with everything beneath it.
  public mutating func removeKeys(where matches: (String) -> Bool) {
    for root in RegistryRoot.allCases {
      existingFile(root) { file in file.removeKeys { matches(root.full($0.path)) } }
    }
  }

  /// Applies a file regedit reads, in order: its values set, `"name"=-` removing a value,
  /// `[-key]` removing a key (docs/modules/wine/registry.md § "Editing the registry").
  public mutating func apply(_ imported: RegistryFile) throws {
    for entry in imported.entries {
      switch entry {
      case .deleteKey(let path):
        try removeKey(path)
      case .key(let key):
        try makeKey(key.path)
        for value in key.values {
          if value.data == .delete {
            try removeValue(key.path, value.name)
          } else {
            try set(key.path, value.name, value.data)
          }
        }
      }
    }
  }

  /// Applies an `EDIT --registry…` edit.
  public mutating func apply(_ edit: RegistryEdit) throws {
    switch edit {
    case .set(let key, let name, let data): try set(key, name, data)
    case .removeValue(let key, let name): try removeValue(key, name)
    case .removeKey(let key): try removeKey(key)
    case .importFile(let file): try apply(file)
    }
  }
}

/// What `EDIT --registry`, `--registry-remove` and `--registry-import` ask
/// (docs/modules/wine/registry.md § "Editing the registry").
public enum RegistryEdit: Equatable, Sendable {
  case set(key: String, name: String?, data: RegistryData)
  case removeValue(key: String, name: String?)
  case removeKey(String)
  case importFile(RegistryFile)

  /// `--registry=<key>\<name>=<data>`, split at the last `\` before the first `=`.
  public static func set(_ text: String) throws -> RegistryEdit {
    guard let equals = text.firstIndex(of: "=") else {
      throw WineError(
        "--registry=\(text) has no =: it's <key>\\<name>=<data>, with @ for the key's default")
    }
    let before = text[..<equals]
    guard let slash = before.lastIndex(of: "\\") else {
      throw WineError(
        "--registry=\(text) names no key: it's <key>\\<name>=<data>, with @ for the key's default"
      )
    }
    let key = String(before[..<slash])
    let name = String(before[before.index(after: slash)...])
    _ = try PrefixRegistry.root(of: key)
    let data = try data(String(text[text.index(after: equals)...]), in: text)
    return .set(key: key, name: name == "@" ? nil : name, data: data)
  }

  /// `--registry-remove=<key>\<name>`, or `<key>\` for the whole key.
  public static func remove(_ text: String) throws -> RegistryEdit {
    if text.hasSuffix("\\") {
      let key = String(text.dropLast())
      _ = try PrefixRegistry.root(of: key)
      return .removeKey(key)
    }
    guard let slash = text.lastIndex(of: "\\") else {
      throw WineError("--registry-remove=\(text) names no key: it's <key>\\<name>, or <key>\\")
    }
    let key = String(text[..<slash])
    let name = String(text[text.index(after: slash)...])
    _ = try PrefixRegistry.root(of: key)
    return .removeValue(key: key, name: name == "@" ? nil : name)
  }

  /// `--registry`'s data: `.reg`'s prefixes for a `dword` or bytes, a quoted string as a
  /// string, anything else a string as written.
  static func data(_ text: String, in whole: String) throws -> RegistryData {
    let lower = text.lowercased()
    if lower.hasPrefix("dword:") {
      let digits = text.dropFirst(6)
      guard (1...8).contains(digits.count), let value = UInt32(digits, radix: 16) else {
        throw WineError("--registry=\(whole): dword: takes up to eight hex digits")
      }
      return .dword(value)
    }
    if lower.hasPrefix("hex:") || lower.hasPrefix("hex(") {
      do {
        let (type, bytes) = try RegistryText.hex(text, line: text, name: "--registry")
        return .bytes(type: type, bytes)
      } catch {
        throw WineError(
          "--registry=\(whole): hex data is bytes in hex separated by commas, as .reg writes them")
      }
    }
    if text.count >= 2 && text.hasPrefix("\"") && text.hasSuffix("\"") {
      return .string(String(text.dropFirst().dropLast()))
    }
    return .string(text)
  }
}
