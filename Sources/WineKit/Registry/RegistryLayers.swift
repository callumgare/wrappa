import Foundation

/// What a registry layer owns: a key, with its subkeys and every value in them, or one
/// value of a key (docs/modules/wine.md § "Registry layers").
public enum RegistryOwner: Hashable, Sendable, Codable {
  /// A key, with its subkeys and every value in them.
  case key(String)
  /// A key's one value; `@` or nil names its default.
  case value(key: String, name: String?)

  /// The key owned, or whose value is owned.
  public var key: String {
    switch self {
    case .key(let key), .value(let key, _): key
    }
  }

  private enum CodingKeys: String, CodingKey { case key, value }

  /// Reads it from its JSON form: a key as text, a value as `{"key", "value"}`.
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

  /// Writes its JSON form, a default value's name as `@`.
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
  /// The layer's `.reg` file.
  public var file: URL
  /// The keys and values it owns.
  public var owns: [RegistryOwner]
  /// Whether each owned key's 32-bit view is owned too (`include-32-bit`, true unless
  /// given false).
  public var includes32Bit: Bool

  /// A layer from its file and what it owns.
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
}

extension RegistryLayer {
  /// Whether composing the layer overrides a change made to the registry beneath it: a
  /// value it takes (`.value`), or a key (`.key`, the whole key removed) at, above or
  /// beneath one it owns, as composing clears what it owns and writes its own
  /// (docs/modules/wine.md § "Registry layers" - composing).
  public func overrides(_ change: RegistryOwner) -> Bool {
    switch change {
    case .value(let key, let name):
      return RegistryOwnership([self]).key(key).takes(
        0, RegistryValue(name: name, data: .string("")))
    case .key(let key):
      let changed = normalFullPath(key)
      return reach.contains { owner in
        let owned = RegistryPath.normal(owner.key)
        return RegistryPath.isAtOrUnderNormal(owned, changed)
          || (owner.isKey && RegistryPath.isAtOrUnderNormal(changed, owned))
      }
    }
  }
}

extension RegistryOwner {
  /// Whether it owns a whole key, rather than one value.
  var isKey: Bool {
    if case .key = self { true } else { false }
  }
}

/// What composing recorded: the layers, in the order placed, and the composed files'
/// owned keys and values once every layer was written, which a split compares Wine's
/// files with (docs/modules/wine.md § "Registry layers").
public struct RegistryComposition: Codable, Sendable, Equatable {
  /// A value written, and the layer it came from.
  public struct Origin: Codable, Sendable, Equatable {
    /// The value's key, by its full path.
    public var key: String
    /// The value's name; nil for the key's default.
    public var value: String?
    /// The layer's file's name.
    public var layer: String
  }

  /// An owned value as it was composed, its data as `.reg` text.
  public struct Owned: Codable, Sendable, Equatable, Hashable {
    /// The value's key, by its full path.
    public var key: String
    /// The value's name; nil for the key's default.
    public var value: String?
    /// Its data, as `.reg` text.
    public var data: String
  }

  /// The layers, in the order placed.
  public var layers: [RegistryLayer]
  /// Each value written, and the layer it came from.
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
    let ownership = RegistryOwnership(layers)
    var origins = Origins()
    var leftOut: [String] = []
    for (index, layer) in layers.enumerated() {
      let file = try readLayer(layer.file)
      let name = layer.file.lastPathComponent
      clear(index, of: ownership, in: &registry)
      // What an earlier layer wrote that this one cleared no longer comes from it.
      origins.removeAll { origin in
        registry.value(origin.key, origin.value) == nil
      }
      for entry in file.entries {
        switch entry {
        case .deleteKey(let path):
          if ownership.key(path).ownsKey(index) {
            try registry.removeKey(path)
            let removed = normalFullPath(path)
            origins.removeAll { RegistryPath.isAtOrUnderNormal(normalFullPath($0.key), removed) }
          } else {
            leftOut.append("\(name): [-\(path)]")
          }
        case .key(let key):
          let full = PerSessionKeys.canonical(key.path)
          let owned = ownership.key(full)
          if key.values.isEmpty {
            if owned.ownsKey(index) {
              try registry.makeKey(full)
            } else {
              leftOut.append("\(name): [\(key.path)]")
            }
          }
          for value in key.values {
            guard owned.takes(index, value) else {
              leftOut.append("\(name): \(key.path)\\\(value.name ?? "@")")
              continue
            }
            let id = identity(owned.normal, value.name)
            origins.forget(id)
            if value.data == .delete {
              try registry.removeValue(full, value.name)
            } else {
              try registry.set(full, value.name, value.data)
              origins.add(id, .init(key: full, value: value.name, layer: name))
            }
          }
        }
      }
    }
    let (owned, ownedKeys) = snapshot(registry, ownership)
    return RegistryComposition(
      layers: layers, from: origins.inOrder, owned: owned, ownedKeys: ownedKeys,
      leftOut: leftOut)
  }

  /// Clears what each layer owns from the files, leaving none of it: what a build's layer
  /// was, once it's split and removed (docs/modules/wine.md § "Registry layers" - at
  /// build).
  public static func clear(_ layers: [RegistryLayer], in registry: inout PrefixRegistry) {
    let ownership = RegistryOwnership(layers)
    for index in layers.indices { clear(index, of: ownership, in: &registry) }
  }

  /// Clears what a layer owns: its values, then the keys it owns whole that are left
  /// empty, deepest first.
  static func clear(
    _ layer: Int, of ownership: RegistryOwnership, in registry: inout PrefixRegistry
  ) {
    registry.removeValues { path in
      let owned = ownership.key(path)
      guard !owned.layers[layer].isEmpty else { return nil }
      return { owned.takes(layer, $0) }
    }
    // The keys it owns whole and left empty; one with an entry that still has values, as a
    // file can list a key twice, isn't.
    let keys = registry.allKeys
    var empty: [String: String] = [:]
    for (path, key) in keys where key.values.isEmpty {
      let normal = normalFullPath(path)
      if empty[normal] == nil && ownership.key(normal: normal).ownsKey(layer) {
        empty[normal] = path
      }
    }
    guard !empty.isEmpty else { return }
    var all: Set<String> = []
    for (path, key) in keys {
      let normal = normalFullPath(path)
      all.insert(normal)
      if !key.values.isEmpty { empty[normal] = nil }
    }
    guard !empty.isEmpty else { return }
    // How many keys are beneath each, so one goes only once nothing is beneath it: the
    // deepest first, each one gone leaving one fewer beneath those above it.
    var beneath: [String: Int] = [:]
    for normal in all {
      for ancestor in RegistryPath.ancestors(of: normal) where empty[ancestor] != nil {
        beneath[ancestor, default: 0] += 1
      }
    }
    var doomed: Set<String> = []
    for (normal, _) in empty.sorted(by: { depth($0.value) > depth($1.value) }) {
      guard beneath[normal, default: 0] == 0 else { continue }
      doomed.insert(normal)
      for ancestor in RegistryPath.ancestors(of: normal) where empty[ancestor] != nil {
        beneath[ancestor, default: 0] -= 1
      }
    }
    registry.removeKeys(exactly: doomed)
  }

  static func depth(_ path: String) -> Int {
    path.split(separator: "\\").count
  }

  /// Every value and key some layer owns, as the files have them now.
  static func snapshot(_ registry: PrefixRegistry, _ ownership: RegistryOwnership) -> (
    [RegistryComposition.Owned], [String]
  ) {
    var owned: [RegistryComposition.Owned] = []
    var keys: [String] = []
    for (path, key) in registry.allKeys {
      let reached = ownership.key(path)
      guard reached.isReached else { continue }
      if reached.isOwned { keys.append(path) }
      for value in key.values where reached.isTaken(value) {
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
    /// The layer changed.
    public var layer: RegistryLayer
    /// What changes in its file, in order.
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
    let ownership = RegistryOwnership(layers)
    var changes: [Int: [Change]] = [:]
    // Values: what was composed against what's there now.
    var then: [String: RegistryComposition.Owned] = [:]
    for owned in composition.owned {
      then[identity(normalFullPath(owned.key), owned.value)] = owned
    }
    var now: [String: (path: String, value: RegistryValue, layer: Int)] = [:]
    let keysNow = registry.allKeys
    for (path, key) in keysNow {
      let reached = ownership.key(path)
      guard reached.isReached else { continue }
      for value in key.values {
        guard let layer = reached.topmost(taking: value) else { continue }
        now[identity(reached.normal, value.name)] = (path, value, layer)
      }
    }
    for (id, (path, value, layer)) in now.sorted(by: { $0.key < $1.key }) {
      let text = RegistryText.dataText(value.data, wine: false)
      guard then[id]?.data != text else { continue }
      changes[layer, default: []].append(.set(path, value))
    }
    let ownedKeys = Set(composition.ownedKeys.map(RegistryPath.normal))
    for (id, owned) in then.sorted(by: { $0.key < $1.key }) where now[id] == nil {
      // A value in a key Wine removed whole goes with the key's deletion.
      if registry.key(owned.key) == nil && ownedKeys.contains(RegistryPath.normal(owned.key)) {
        continue
      }
      let value = RegistryValue(name: owned.value, data: .delete)
      guard let layer = ownership.key(owned.key).topmost(taking: value) else { continue }
      changes[layer, default: []].append(.set(owned.key, value))
    }
    // Keys: removed ones as deletions, new empty ones made.
    let normalsNow = Set(keysNow.map { RegistryPath.normal($0.path) })
    let removed = composition.ownedKeys.filter { !normalsNow.contains(RegistryPath.normal($0)) }
    let removedNormals = Set(removed.map(RegistryPath.normal))
    for path in removed
    where !RegistryPath.ancestors(of: RegistryPath.normal(path)).contains(where: {
      removedNormals.contains($0)
    }) {
      guard let layer = ownership.key(path).topmostOwner else { continue }
      changes[layer, default: []].append(.deleteKey(path))
    }
    for (path, key) in keysNow
    where key.values.isEmpty && !ownedKeys.contains(RegistryPath.normal(path)) {
      guard let layer = ownership.key(path).topmostOwner else { continue }
      changes[layer, default: []].append(.makeKey(path))
    }
    let (owned, nextKeys) = snapshot(registry, ownership)
    var next = composition
    next.owned = owned
    next.ownedKeys = nextKeys
    let splits = changes.keys.sorted().map { Split(layer: layers[$0], changes: changes[$0] ?? []) }
    return (splits, next)
  }

  /// A value's identity, by its key's normal path and its name.
  static func identity(_ normal: String, _ name: String?) -> String {
    normal + "\u{0}" + (name?.lowercased() ?? "@")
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
}
