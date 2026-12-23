import Foundation

// What the per-session rules and the registry layers say of a key, worked out once a key,
// not once a value, from rules and owners made normal once: a prefix's registry has tens of
// thousands of values, and composing, splitting and packing ask of every one
// (docs/modules/wine/registry.md § "Registry layers", § "Per-session and per-Mac keys").

/// A value's name as compared: nil for the key's default (`@` or nil), lower-cased.
func normalName(_ name: String?) -> String? {
  name == nil || name == "@" ? nil : name!.lowercased()
}

/// A full path made normal for matching: its root written as the module writes it, then
/// lower-cased (`RegistryPath.normal`).
func normalFullPath(_ path: String) -> String {
  RegistryPath.normal(PerSessionKeys.canonical(path))
}

/// A normal path through `CurrentControlSet` as `ControlSet001`'s
/// (docs/modules/wine/registry.md § "Per-session and per-Mac keys" - CurrentControlSet is ControlSet001).
func throughControlSet(_ normal: String) -> String {
  let link = "hklm\\system\\currentcontrolset"
  guard RegistryPath.isAtOrUnderNormal(normal, link) else { return normal }
  return "hklm\\system\\controlset001" + normal.dropFirst(link.count)
}

/// `PerSessionKeys`' lists, made normal once, with their 32-bit views and the control set.
struct PerSessionRules: Sendable {
  /// The whole keys.
  let keys: [String]
  /// The single values, by key; `identity` marks `MachineGuid`.
  let singles: [(key: String, name: String?, identity: Bool)]
  /// The font keys.
  let fontKeys: [String]

  static let shared = PerSessionRules()

  private init() {
    keys = PerSessionKeys.keys.map(PerSessionKeys.controlSet).flatMap(PerSessionKeys.withView)
      .map(RegistryPath.normal)
    let named =
      PerSessionKeys.values.map { ($0.key, $0.name, false) } + [
        (PerSessionKeys.machineGuid.key, PerSessionKeys.machineGuid.name, true)
      ]
    singles = named.flatMap { key, name, identity in
      PerSessionKeys.withView(PerSessionKeys.controlSet(key)).map {
        (RegistryPath.normal($0), normalName(name), identity)
      }
    }
    fontKeys = PerSessionKeys.fontKeys.flatMap(PerSessionKeys.withView).map(RegistryPath.normal)
  }

  /// Whether a normal path, through the control set, is a per-session key or beneath one.
  func isPerSessionKey(resolved: String) -> Bool {
    keys.contains { RegistryPath.isAtOrUnderNormal(resolved, $0) }
  }

  /// What the rules say of one key, by its normal path.
  func key(normal: String) -> PerSessionKey {
    let resolved = throughControlSet(normal)
    var names: [(String?, Bool)] = []
    for single in singles where single.key == resolved {
      names.append((single.name, single.identity))
    }
    return PerSessionKey(
      whole: isPerSessionKey(resolved: resolved), singles: names,
      fonts: fontKeys.contains(resolved))
  }

  /// What the rules say of one key, by its full path.
  func key(_ path: String) -> PerSessionKey {
    key(normal: normalFullPath(path))
  }
}

/// What the per-session rules say of one key.
struct PerSessionKey {
  /// Whether it's a per-session key, or beneath one.
  let whole: Bool
  /// The single values in it, by name, and whether each is `MachineGuid`.
  let singles: [(name: String?, identity: Bool)]
  /// Whether it's a key of fonts.
  let fonts: Bool

  /// Whether a value of the key is the Mac's or the session's
  /// (`PerSessionKeys.isPerSession`).
  func isPerSession(_ value: RegistryValue, includingIdentity: Bool) -> Bool {
    if whole { return true }
    if !singles.isEmpty {
      let name = normalName(value.name)
      if singles.contains(where: { $0.name == name && (includingIdentity || !$0.identity) }) {
        return true
      }
    }
    if fonts, let text = value.data.text, PerSessionKeys.isOutsidePrefix(text) { return true }
    return false
  }
}

/// What a list of layers owns, made normal once: asked of a key, it says which values and
/// whether the key itself each layer owns.
struct RegistryOwnership {
  /// One of a layer's owners, with what the rules say of its key worked out.
  enum Owner {
    /// A key, with everything beneath it: whether it's a per-session key itself, and the
    /// single values' names its key is (or has the view) of.
    case key(String, perSession: Bool, singles: Set<String?>)
    /// One value of a key.
    case value(String, name: String?)
  }

  /// Each layer's owners, in the layers' order.
  let layers: [[Owner]]

  init(_ layers: [RegistryLayer]) {
    let rules = PerSessionRules.shared
    self.layers = layers.map { layer in
      layer.reach.map { owner in
        let normal = RegistryPath.normal(owner.key)
        switch owner {
        case .key:
          // As `isSingleValueKey` names them: by the single's key and its view, as written.
          let singles = (PerSessionKeys.values + [PerSessionKeys.machineGuid]).filter { single in
            PerSessionKeys.withView(single.key).contains { RegistryPath.normal($0) == normal }
          }
          return .key(
            normal,
            perSession: rules.isPerSessionKey(resolved: throughControlSet(normal)),
            singles: Set(singles.map { normalName($0.name) }))
        case .value(_, let name):
          return .value(normal, name: normalName(name))
        }
      }
    }
  }

  /// What the layers own of a key, by its full path.
  func key(_ path: String) -> KeyOwnership {
    key(normal: normalFullPath(path))
  }

  /// What the layers own of a key, by its normal path.
  func key(normal: String) -> KeyOwnership {
    var reaching: [KeyOwnership.Reach] = []
    var any = false
    for owners in layers {
      var reach = KeyOwnership.Reach()
      for owner in owners {
        switch owner {
        case .key(let key, let perSession, let singles):
          if RegistryPath.isAtOrUnderNormal(normal, key) {
            reach.keys.append((perSession, singles))
          }
        case .value(let key, let name):
          if key == normal { reach.values.insert(name) }
        }
      }
      any = any || !reach.isEmpty
      reaching.append(reach)
    }
    // The rules are asked only of a key some layer reaches.
    let rules = any ? PerSessionRules.shared.key(normal: normal) : nil
    return KeyOwnership(normal: normal, layers: reaching, rules: rules)
  }
}

/// What a list of layers owns of one key.
struct KeyOwnership {
  /// What one layer's owners reach of the key.
  struct Reach {
    /// Its key owners at or above the key: whether each is a per-session key, and the
    /// single values' names its key is of.
    var keys: [(perSession: Bool, singles: Set<String?>)] = []
    /// The names its value owners name in the key.
    var values: Set<String?> = []

    var isEmpty: Bool { keys.isEmpty && values.isEmpty }
  }

  /// The key's normal path.
  let normal: String
  /// What each layer reaches, in the layers' order.
  let layers: [Reach]
  /// What the per-session rules say of the key; nil when no layer reaches it.
  let rules: PerSessionKey?

  /// Whether any layer reaches the key: when none does, none takes any of its values, nor
  /// owns it.
  var isReached: Bool { rules != nil }

  /// Whether a layer takes a value of the key: it owns it, and, if it's the Mac's or the
  /// session's, it names its key or the value itself rather than a key above it.
  func takes(_ layer: Int, _ value: RegistryValue) -> Bool {
    let reach = layers[layer]
    if reach.isEmpty { return false }
    let name = normalName(value.name)
    if reach.values.contains(name) { return true }
    if reach.keys.isEmpty { return false }
    let session = rules?.isPerSession(value, includingIdentity: true) ?? false
    return reach.keys.contains { !session || $0.perSession || $0.singles.contains(name) }
  }

  /// Whether a layer owns the key whole: it or one above it, and, for a per-session key,
  /// naming it.
  func ownsKey(_ layer: Int) -> Bool {
    let whole = rules?.whole ?? false
    return layers[layer].keys.contains { !whole || $0.perSession }
  }

  /// Whether some layer takes a value.
  func isTaken(_ value: RegistryValue) -> Bool {
    isReached && layers.indices.contains { takes($0, value) }
  }

  /// Whether some layer owns the key whole.
  var isOwned: Bool {
    isReached && layers.indices.contains { ownsKey($0) }
  }

  /// The topmost layer that takes a value.
  func topmost(taking value: RegistryValue) -> Int? {
    guard isReached else { return nil }
    return layers.indices.reversed().first { takes($0, value) }
  }

  /// The topmost layer that owns the key whole.
  var topmostOwner: Int? {
    guard isReached else { return nil }
    return layers.indices.reversed().first { ownsKey($0) }
  }
}
