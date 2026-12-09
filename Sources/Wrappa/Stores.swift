import Foundation
import WrappaRuntime

@_exported import struct WrappaRuntime.LockHolder
@_exported import struct WrappaRuntime.LockState
@_exported import enum WrappaRuntime.StoreRetention
@_exported import enum WrappaRuntime.StoreSharing

extension Wrappa {
  /// The kept and cache stores on the Mac: `wrappa store list` and `remove`
  /// (docs/swift-api.md § "Stores and layers").
  public var stores: Stores { Stores(roots: configuration.roots) }
}

/// The stores on the Mac, found through the index of apps with stores and wrappa's own
/// folders (docs/wrappfile/stores.md § "Where each lives", docs/cli.md § "wrappa store").
public struct Stores: Sendable {
  package let roots: Roots

  package init(roots: Roots) {
    self.roots = roots
  }

  /// Whose store to remove.
  public enum Sharing: Sendable, Hashable {
    /// One app's store shared by its app.
    case app(String)
    /// That key's store of every app in the index.
    case allApps
    /// The store shared by key.
    case shared
  }

  /// The kept and cache stores, each with its retention, its sharing, its size and its
  /// lock's state. Session stores are never listed.
  public func list() async throws -> [StoreInfo] {
    do {
      return try StoreCatalog.list(roots: roots).map(StoreInfo.init)
    } catch let error as StoreError {
      throw WrappaError(store: error)
    }
  }

  /// Removes a key's store, as docs/wrappfile/stores.md § "How a lock is held" says: one
  /// whose lock is held is left alone, failing with `store-locked` and naming the holder;
  /// it doesn't wait. `retention` is needed only when a kept and a cache store have the
  /// key; missing then, or given otherwise, fails with `invalid-request`, as does a key
  /// that breaks the rules. A key is case-insensitive. No such store fails with
  /// `store-not-found`.
  public func remove(key: String, sharing: Sharing, retention: StoreRetention? = nil)
    async throws
  {
    let whose: StoreCatalog.Whose =
      switch sharing {
      case .app(let id): .app(id)
      case .allApps: .allApps
      case .shared: .shared
      }
    do {
      try StoreCatalog.remove(key: key, whose: whose, retention: retention, roots: roots)
    } catch let error as StoreError {
      throw WrappaError(store: error)
    }
  }

  /// The listing as `wrappa store list --format json` prints it, every field always
  /// present (docs/cli.md § "wrappa store").
  public static func json(_ stores: [StoreInfo]) -> JSONValue {
    .object(["format": "wrappa-stores/1", "stores": .array(stores.map(\.json))])
  }
}

/// One store on the Mac, as `wrappa store list` shows it.
public struct StoreInfo: Sendable, Hashable {
  /// Its store key, lower-cased.
  public var key: String
  public var retention: StoreRetention
  public var sharedBy: StoreSharing
  /// The app whose store it is; nil for one shared by key.
  public var app: String?
  /// Bytes: its whole folder, `contents/` and `store.json`.
  public var size: Int64
  /// Its folder.
  public var path: URL
  /// Its lock's state; nil for a store without one.
  public var lock: LockState?

  init(_ entry: StoreCatalog.Entry) {
    key = entry.key
    retention = entry.retention
    sharedBy = entry.sharedBy
    app = entry.app
    size = entry.size
    path = entry.folder
    lock = entry.lock
  }

  /// The store as `--format json` prints it.
  public var json: JSONValue {
    let lock: JSONValue =
      self.lock.map { state in
        .object([
          "held": .bool(state.held),
          "holder": state.holder.map { holder in
            .object([
              "pid": .number(Double(holder.pid)), "kind": .string(holder.kind.rawValue),
              "app": .string(holder.app), "since": .string(holder.since),
            ])
          } ?? .null,
        ])
      } ?? .null
    var shownPath = path.standardizedFileURL.path(percentEncoded: false)
    if shownPath.count > 1, shownPath.hasSuffix("/") { shownPath.removeLast() }
    return .object([
      "key": .string(key), "retention": .string(retention.rawValue),
      "shared-by": .string(sharedBy.rawValue), "app": app.map(JSONValue.string) ?? .null,
      "size": .number(Double(size)), "path": .string(shownPath), "lock": lock,
    ])
  }
}

extension WrappaError.Code {
  /// What was asked for is wrong as asked (a bad store key, or `--retention` where it
  /// isn't needed or missing where it is): the CLI's "the command line was wrong".
  public static let invalidRequest = Self(rawValue: "invalid-request")
  /// No such store on the Mac.
  public static let storeNotFound = Self(rawValue: "store-not-found")
  /// The store's lock is held by another, so it was left alone.
  public static let storeLocked = Self(rawValue: "store-locked")
  /// A store couldn't be read, made or removed: its files, or its recorded declaration.
  public static let storeFailed = Self(rawValue: "store-failed")
}

extension WrappaError {
  /// A store's failure as a `WrappaError`.
  init(store error: StoreError) {
    let code: Code =
      switch error.kind {
      case .wrongRequest: .invalidRequest
      case .notFound: .storeNotFound
      case .locked: .storeLocked
      default: .storeFailed
      }
    self.init(code: code, summary: error.message)
  }
}
