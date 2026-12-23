import Foundation

/// How long a store is kept: docs/wrapp/instructions/store.md § "STORE" (`--retention`).
public enum StoreRetention: String, Codable, Sendable, Hashable, CaseIterable {
  /// What the person made: never reached by a build.
  case keep
  /// What a build or app keeps, which can be made again.
  case cache
  /// One build's or launch's, removed when it ends.
  case session
}

/// Who shares a store or a lock: docs/wrapp/instructions/store.md § "STORE" (`--shared-by`).
public enum StoreSharing: String, Codable, Sendable, Hashable, CaseIterable {
  /// One for each app id.
  case appBundleID = "app-bundle-id"
  /// One for every app that declares the key.
  case key
}

/// A lock, as a store's declaration names it: its key and sharing, never a `.wap` file's
/// name for a `LOCK` (docs/wrapp/instructions/store.md § "STORE").
public struct StoreLockKey: Codable, Sendable, Hashable {
  /// The lock's key, lower-cased.
  public var key: String
  /// Who shares the lock: one for each app, or one for every app that names its key.
  public var sharedBy: StoreSharing

  /// A lock by its key, lower-cased here, and its sharing.
  public init(key: String, sharedBy: StoreSharing) {
    self.key = StoreKey.onDisk(key)
    self.sharedBy = sharedBy
  }

  enum CodingKeys: String, CodingKey {
    case key
    case sharedBy = "shared-by"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      key: try container.decode(String.self, forKey: .key),
      sharedBy: try container.decode(StoreSharing.self, forKey: .sharedBy))
  }
}

/// A store's recorded declaration, its `store.json`:
/// docs/internals/building.md § "A store's folder".
public struct StoreDeclaration: Codable, Sendable, Hashable {
  /// `wrappa-store/1`.
  public static let format = "wrappa-store/1"

  /// The store's key, lower-cased.
  public var key: String
  /// How long the store is kept.
  public var retention: StoreRetention
  /// Who shares the store.
  public var sharedBy: StoreSharing
  /// The app's id for a store shared by `app-bundle-id`; nil for one shared by `key`, and
  /// for a build's session store.
  public var app: String?
  /// The store's lock, or nil without `--exclusive`.
  public var lock: StoreLockKey?

  /// A declaration, its key lower-cased.
  public init(
    key: String, retention: StoreRetention, sharedBy: StoreSharing, app: String?,
    lock: StoreLockKey?
  ) {
    self.key = StoreKey.onDisk(key)
    self.retention = retention
    self.sharedBy = sharedBy
    self.app = app
    self.lock = lock
  }

  enum CodingKeys: String, CodingKey {
    case format, key, retention, app, lock
    case sharedBy = "shared-by"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let format = try container.decode(String.self, forKey: .format)
    guard format == Self.format else {
      throw DecodingError.dataCorruptedError(
        forKey: .format, in: container, debugDescription: "not \(Self.format): \(format)")
    }
    self.init(
      key: try container.decode(String.self, forKey: .key),
      retention: try container.decode(StoreRetention.self, forKey: .retention),
      sharedBy: try container.decode(StoreSharing.self, forKey: .sharedBy),
      app: try container.decodeIfPresent(String.self, forKey: .app),
      lock: try container.decodeIfPresent(StoreLockKey.self, forKey: .lock))
  }

  /// Every field is written, `null` included.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(Self.format, forKey: .format)
    try container.encode(key, forKey: .key)
    try container.encode(retention, forKey: .retention)
    try container.encode(sharedBy, forKey: .sharedBy)
    try container.encode(app, forKey: .app)
    try container.encode(lock, forKey: .lock)
  }

  /// `store.json`'s text, its fields in the spec's order, and a line break.
  public var jsonText: String {
    let lock =
      self.lock.map {
        "{\"key\": \(jsonString($0.key)), \"shared-by\": \(jsonString($0.sharedBy.rawValue))}"
      } ?? "null"
    return "{\"format\": \(jsonString(Self.format)), \"key\": \(jsonString(key)), "
      + "\"retention\": \(jsonString(retention.rawValue)), "
      + "\"shared-by\": \(jsonString(sharedBy.rawValue)), "
      + "\"app\": \(app.map(jsonString) ?? "null"), \"lock\": \(lock)}\n"
  }

  /// Reads `store.json`'s text.
  public init(jsonText data: Data) throws {
    self = try JSONDecoder().decode(StoreDeclaration.self, from: data)
  }

  /// The declaration in words, for an error naming two.
  public var summary: String {
    let lock = self.lock.map { "the lock \($0.key) shared by \($0.sharedBy.rawValue)" } ?? "no lock"
    return
      "retention \(retention.rawValue), shared by \(sharedBy.rawValue)\(app.map { " (app \($0))" } ?? ""), \(lock)"
  }
}

/// A string as JSON text.
func jsonString(_ text: String) -> String {
  let data = try? JSONSerialization.data(
    withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
  return data.map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
}

/// The rules for a store key, and a lock's: docs/wrapp/instructions/store.md § "STORE".
public enum StoreKey {
  /// What's wrong with a key, or nil when it's a key: letters, digits, `.`, `-` and `_`,
  /// not starting with `.`.
  public static func problem(_ text: String) -> String? {
    if text.isEmpty {
      return "a store key can't be empty"
    }
    if text.hasPrefix(".") {
      return "the store key \(text) starts with `.`"
    }
    let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
    if let bad = text.first(where: { !allowed.contains($0) }) {
      return
        "the store key \(text) has `\(bad)`: a key is letters, digits, `.`, `-` and `_`"
    }
    return nil
  }

  /// A key as it's written on disk, lower-cased: keys are case-insensitive.
  public static func onDisk(_ text: String) -> String {
    text.lowercased()
  }
}

/// The rules for an app id a store's folders are worked out from:
/// docs/wrapp/instructions/app.md § "APP".
public enum StoreAppID {
  /// What's wrong with an app id for a store, or nil. `wrappa` is refused, so an app's
  /// folders are never the ones stores shared by key use; and one that isn't a single
  /// folder's name couldn't name one.
  public static func problem(_ id: String) -> String? {
    if id.lowercased() == "wrappa" {
      return "the app id `wrappa` is refused: it's the folder stores shared by key use"
    }
    if id.isEmpty || id == "." || id == ".." || id.hasPrefix(".") || id.contains("/")
      || id.contains("\0")
    {
      return "the app id `\(id)` can't name a folder"
    }
    return nil
  }
}
