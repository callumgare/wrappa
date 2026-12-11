import CryptoKit
import Foundation

/// What a registry layer owns: a key, with its subkeys and every value in them, or one
/// value of a key (docs/modules/wine.md § "Registry layers").
public enum RegistryOwner: Hashable, Sendable, Codable {
  case key(String)
  /// A key's one value; `@` or nil names its default.
  case value(key: String, name: String?)

  public var key: String {
    switch self {
    case .key(let key), .value(let key, _): key
    }
  }

  private enum CodingKeys: String, CodingKey { case key, value }

  public init(from decoder: any Decoder) throws {
    if let key = try? decoder.singleValueContainer().decode(String.self) {
      self = .key(key)
      return
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let key = try container.decode(String.self, forKey: .key)
    if container.contains(.value) {
      let name = try container.decodeIfPresent(String.self, forKey: .value)
      self = .value(key: key, name: name == "@" ? nil : name)
    } else {
      self = .key(key)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .key(let key):
      var container = encoder.singleValueContainer()
      try container.encode(key)
    case .value(let key, let name):
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(key, forKey: .key)
      try container.encode(name ?? "@", forKey: .value)
    }
  }
}

/// A registry layer: a `.reg` file regedit reads, and what it owns.
public struct RegistryLayer: Hashable, Sendable, Codable {
  public var file: URL
  public var owns: [RegistryOwner]
  /// Whether each owned key's 32-bit view is owned too (`include-32-bit`, true unless
  /// given false).
  public var includes32Bit: Bool

  public init(file: URL, owns: [RegistryOwner], includes32Bit: Bool = true) {
    self.file = file
    self.owns = owns
    self.includes32Bit = includes32Bit
  }

  private enum CodingKeys: String, CodingKey {
    case file, owns
    case includes32Bit = "include-32-bit"
  }

  /// The owners, with their 32-bit views when they're owned too.
  var reach: [RegistryOwner] {
    owns.flatMap { owner -> [RegistryOwner] in
      let key = PerSessionKeys.canonical(owner.key)
      let keys = includes32Bit ? PerSessionKeys.withView(key) : [key]
      return keys.map { key in
        switch owner {
        case .key: .key(key)
        case .value(_, let name): .value(key: key, name: name)
        }
      }
    }
  }

  /// Whether the layer takes a value: it owns it, and, if it's the Mac's or the session's,
  /// it names its key or the value itself rather than a key above it.
  func takes(key path: String, value: RegistryValue) -> Bool {
    let full = PerSessionKeys.canonical(path)
    let session = PerSessionKeys.isPerSession(key: full, value: value, includingIdentity: true)
    return reach.contains { owner in
      switch owner {
      case .value(let key, let name):
        return RegistryPath.same(key, full) && RegistryPath.sameName(name, value.name)
      case .key(let key):
        guard RegistryPath.isAtOrUnder(full, key) else { return false }
        return !session || PerSessionKeys.isPerSessionKey(key)
          || PerSessionKeys.isSingleValueKey(key, value)
      }
    }
  }

  /// Whether the layer owns a key whole: it or one above it, and, for a per-session key,
  /// naming it.
  func ownsKey(_ path: String) -> Bool {
    let full = PerSessionKeys.canonical(path)
    let session = PerSessionKeys.isPerSessionKey(full)
    return reach.contains { owner in
      guard case .key(let key) = owner, RegistryPath.isAtOrUnder(full, key) else { return false }
      return !session || PerSessionKeys.isPerSessionKey(key)
    }
  }
}

extension PerSessionKeys {
  /// Whether an owned key is itself a single per-session value's key, so owning it names
  /// that value.
  static func isSingleValueKey(_ key: String, _ value: RegistryValue) -> Bool {
    (values + [machineGuid]).contains { single in
      withView(single.key).contains { RegistryPath.same($0, key) }
        && RegistryPath.sameName(single.name, value.name)
    }
  }
}

/// What composing recorded: the layers, in the order placed, and the composed files'
/// owned keys and values once every layer was written, which a split compares Wine's
/// files with (docs/modules/wine.md § "Registry layers").
public struct RegistryComposition: Codable, Sendable, Equatable {
  /// A value written, and the layer it came from.
  public struct Origin: Codable, Sendable, Equatable {
    public var key: String
    /// The value's name; nil for the key's default.
    public var value: String?
    /// The layer's file's name.
    public var layer: String
  }

  /// An owned value as it was composed, its data as `.reg` text.
  public struct Owned: Codable, Sendable, Equatable, Hashable {
    public var key: String
    public var value: String?
    public var data: String
  }

  public var layers: [RegistryLayer]
  public var from: [Origin]
  /// Every value some layer takes, as composed.
  public var owned: [Owned]
  /// Every key some layer owns whole, as composed.
  public var ownedKeys: [String]
  /// What a layer's file held that the layer doesn't own, left out, for the log.
  public var leftOut: [String]

  private enum CodingKeys: String, CodingKey {
    case layers, from, owned
    case ownedKeys = "owned-keys"
    case leftOut = "left-out"
  }
}

/// Composing layers over the prefix's files, and splitting what Wine changed back into
/// them (docs/modules/wine.md § "Registry layers").
public enum RegistryLayers {
  /// Composes layers over the files, in the order placed: what each owns is cleared, then
  /// what it owns of its file is written, so the last has the final say.
  public static func compose(_ layers: [RegistryLayer], into registry: inout PrefixRegistry)
    throws -> RegistryComposition
  {
    var from: [RegistryComposition.Origin] = []
    var leftOut: [String] = []
    func forget(_ key: String, _ name: String?) {
      from.removeAll { RegistryPath.same($0.key, key) && RegistryPath.sameName($0.value, name) }
    }
    for layer in layers {
      let file = try readLayer(layer.file)
      let name = layer.file.lastPathComponent
      clear(layer, in: &registry)
      // What an earlier layer wrote that this one cleared no longer comes from it.
      from.removeAll { origin in
        registry.value(origin.key, origin.value) == nil
      }
      for entry in file.entries {
        switch entry {
        case .deleteKey(let path):
          if layer.ownsKey(path) {
            try registry.removeKey(path)
            from.removeAll { RegistryPath.isAtOrUnder($0.key, PerSessionKeys.canonical(path)) }
          } else {
            leftOut.append("\(name): [-\(path)]")
          }
        case .key(let key):
          let full = PerSessionKeys.canonical(key.path)
          if key.values.isEmpty {
            if layer.ownsKey(full) {
              try registry.makeKey(full)
            } else {
              leftOut.append("\(name): [\(key.path)]")
            }
          }
          for value in key.values {
            guard layer.takes(key: full, value: value) else {
              leftOut.append("\(name): \(key.path)\\\(value.name ?? "@")")
              continue
            }
            forget(full, value.name)
            if value.data == .delete {
              try registry.removeValue(full, value.name)
            } else {
              try registry.set(full, value.name, value.data)
              from.append(.init(key: full, value: value.name, layer: name))
            }
          }
        }
      }
    }
    let (owned, ownedKeys) = snapshot(registry, layers)
    return RegistryComposition(
      layers: layers, from: from, owned: owned, ownedKeys: ownedKeys, leftOut: leftOut)
  }

  /// Clears what a layer owns: its values, then the keys it owns whole that are left
  /// empty, deepest first.
  static func clear(_ layer: RegistryLayer, in registry: inout PrefixRegistry) {
    registry.removeValues { key, value in layer.takes(key: key, value: value) }
    let candidates = registry.allKeys
      .filter { layer.ownsKey($0.path) && $0.key.values.isEmpty }
      .map(\.path)
      .sorted { depth($0) > depth($1) }
    for path in candidates {
      let keys = registry.allKeys
      let empty = keys.first { RegistryPath.same($0.path, path) }?.key.values.isEmpty ?? false
      let beneath = keys.contains {
        !RegistryPath.same($0.path, path) && RegistryPath.isAtOrUnder($0.path, path)
      }
      if empty && !beneath { try? registry.removeKey(path) }
    }
  }

  static func depth(_ path: String) -> Int {
    path.split(separator: "\\").count
  }

  /// Every value and key some layer owns, as the files have them now.
  static func snapshot(_ registry: PrefixRegistry, _ layers: [RegistryLayer]) -> (
    [RegistryComposition.Owned], [String]
  ) {
    var owned: [RegistryComposition.Owned] = []
    var keys: [String] = []
    for (path, key) in registry.allKeys {
      if layers.contains(where: { $0.ownsKey(path) }) { keys.append(path) }
      for value in key.values where layers.contains(where: { $0.takes(key: path, value: value) }) {
        owned.append(
          .init(key: path, value: value.name, data: RegistryText.dataText(value.data, wine: false)))
      }
    }
    return (owned, keys)
  }

  /// A change a split makes to a layer's file.
  public enum Change: Sendable, Equatable {
    /// A value set, or deleted (`.delete`), by its key's full path.
    case set(String, RegistryValue)
    /// A key deleted, with everything beneath it.
    case deleteKey(String)
    /// An empty key made.
    case makeKey(String)
  }

  /// What a split changes in one layer's file.
  public struct Split: Sendable, Equatable {
    public var layer: RegistryLayer
    public var changes: [Change]

    /// The changes made to a file.
    public func applied(to file: RegistryFile) -> RegistryFile {
      var file = file
      for change in changes {
        switch change {
        case .set(let path, let value): file.setLayerValue(path, value)
        case .deleteKey(let path): file.deleteLayerKey(path)
        case .makeKey(let path): file.withKey(regeditPath(path)) { _ in }
        }
      }
      return file
    }
  }

  /// Splits what Wine changed of what layers own back into them: each difference from what
  /// was composed goes to the topmost layer that takes it; one no layer takes stays in the
  /// files. Returns what changes in each layer's file (only those that change), and the
  /// composition to compare the next split with.
  public static func split(_ registry: PrefixRegistry, from composition: RegistryComposition)
    -> (splits: [Split], composition: RegistryComposition)
  {
    let layers = composition.layers
    var changes: [Int: [Change]] = [:]
    func topmost(_ picks: (RegistryLayer) -> Bool) -> Int? {
      layers.indices.reversed().first { picks(layers[$0]) }
    }
    // Values: what was composed against what's there now.
    var then: [String: RegistryComposition.Owned] = [:]
    for owned in composition.owned { then[identity(owned.key, owned.value)] = owned }
    var now: [String: (String, RegistryValue)] = [:]
    for (path, key) in registry.allKeys {
      for value in key.values where layers.contains(where: { $0.takes(key: path, value: value) }) {
        now[identity(path, value.name)] = (path, value)
      }
    }
    for (id, (path, value)) in now.sorted(by: { $0.key < $1.key }) {
      let text = RegistryText.dataText(value.data, wine: false)
      guard then[id]?.data != text,
        let index = topmost({ $0.takes(key: path, value: value) })
      else { continue }
      changes[index, default: []].append(.set(path, value))
    }
    let ownedKeys = Set(composition.ownedKeys.map(RegistryPath.normal))
    for (id, owned) in then.sorted(by: { $0.key < $1.key }) where now[id] == nil {
      // A value in a key Wine removed whole goes with the key's deletion.
      if registry.key(owned.key) == nil && ownedKeys.contains(RegistryPath.normal(owned.key)) {
        continue
      }
      let value = RegistryValue(name: owned.value, data: .delete)
      guard let index = topmost({ $0.takes(key: owned.key, value: value) }) else { continue }
      changes[index, default: []].append(.set(owned.key, value))
    }
    // Keys: removed ones as deletions, new empty ones made.
    let keysNow = Set(registry.allKeys.map { RegistryPath.normal($0.path) })
    let removed = composition.ownedKeys.filter { !keysNow.contains(RegistryPath.normal($0)) }
    for path in removed
    where !removed.contains(where: {
      !RegistryPath.same($0, path) && RegistryPath.isAtOrUnder(path, $0)
    }) {
      guard let index = topmost({ $0.ownsKey(path) }) else { continue }
      changes[index, default: []].append(.deleteKey(path))
    }
    for (path, key) in registry.allKeys
    where key.values.isEmpty && !ownedKeys.contains(RegistryPath.normal(path)) {
      guard let index = topmost({ $0.ownsKey(path) }) else { continue }
      changes[index, default: []].append(.makeKey(path))
    }
    let (owned, nextKeys) = snapshot(registry, layers)
    var next = composition
    next.owned = owned
    next.ownedKeys = nextKeys
    let splits = changes.keys.sorted().map { Split(layer: layers[$0], changes: changes[$0] ?? []) }
    return (splits, next)
  }

  static func identity(_ key: String, _ name: String?) -> String {
    RegistryPath.normal(PerSessionKeys.canonical(key)) + "\u{0}" + (name?.lowercased() ?? "@")
  }

  /// A layer's file, or an empty one when it isn't there yet.
  static func readLayer(_ url: URL) throws -> RegistryFile {
    guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
      return .emptyRegedit
    }
    return try RegistryFile(contentsOf: url)
  }

  /// A full path as a file regedit reads writes it (`HKEY_CURRENT_USER\…`).
  static func regeditPath(_ path: String) -> String {
    guard let (root, rest) = RegistryRoot.split(path) else { return path }
    return rest.isEmpty ? root.regeditName : "\(root.regeditName)\\\(rest)"
  }

  /// Splits into each layer's file on disk under its lock and compare-and-set
  /// ([update]), the split's changes made to the file as read under the lock. Returns the
  /// composition to compare the next split with.
  public static func splitIntoFiles(
    _ registry: PrefixRegistry, from composition: RegistryComposition
  ) throws -> RegistryComposition {
    let (splits, next) = split(registry, from: composition)
    for split in splits {
      try update(split.layer.file) { split.applied(to: $0) }
    }
    return next
  }

  /// Changes a layer's file under its lock and compare-and-set: an `flock` on
  /// `<file>.lock`, held from reading the file to writing it, and the write made only if
  /// the file's SHA-256 is unchanged just before; otherwise done again from a fresh read,
  /// once, then refused (docs/modules/wine.md § "Registry layers").
  public static func update(
    _ url: URL, _ change: (RegistryFile) throws -> RegistryFile
  ) throws {
    let lockPath = url.path(percentEncoded: false) + ".lock"
    let descriptor = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else {
      throw WineError(
        "\(url.lastPathComponent)'s lock couldn't be opened: \(String(cString: strerror(errno)))")
    }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else {
      throw WineError("\(url.lastPathComponent)'s lock couldn't be taken")
    }
    defer { flock(descriptor, LOCK_UN) }
    for _ in 0..<2 {
      let before = hash(of: url)
      let changed = try change(readLayer(url))
      guard hash(of: url) == before else { continue }
      try changed.write(to: url)
      return
    }
    throw WineError(
      "\(url.lastPathComponent) changed while the registry was being split into it, twice: the split wasn't written"
    )
  }

  /// A file's SHA-256, or nil when it isn't there.
  static func hash(of url: URL) -> String? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

extension RegistryFile {
  /// Sets (or deletes, for `.delete`) a value in a layer's file, written as regedit writes
  /// it, after any deletion of its key.
  mutating func setLayerValue(_ path: String, _ value: RegistryValue) {
    let regedit = RegistryLayers.regeditPath(path)
    let deleted = entries.lastIndex { entry in
      if case .deleteKey(let key) = entry {
        return RegistryPath.isAtOrUnder(path, PerSessionKeys.canonical(key))
      }
      return false
    }
    if let deleted, keyIndex(regedit).map({ $0 < deleted }) ?? true {
      entries.append(.key(RegistryKey(path: regedit, values: [value])))
    } else {
      withKey(regedit) { $0.set(value) }
    }
  }

  /// Deletes a key in a layer's file: its entries and those beneath it go, and a deletion
  /// is written.
  mutating func deleteLayerKey(_ path: String) {
    let regedit = RegistryLayers.regeditPath(path)
    entries.removeAll { entry in
      switch entry {
      case .key(let key): RegistryPath.isAtOrUnder(PerSessionKeys.canonical(key.path), path)
      case .deleteKey(let key): RegistryPath.same(PerSessionKeys.canonical(key), path)
      }
    }
    entries.append(.deleteKey(regedit))
  }
}
