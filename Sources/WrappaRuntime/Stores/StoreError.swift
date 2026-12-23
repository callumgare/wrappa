import Foundation

/// Why a store couldn't be found, made, checked, locked or removed.
public struct StoreError: Error, Sendable, CustomStringConvertible {
  /// What kind of failure it is.
  public var kind: Kind
  /// What went wrong, naming the store's key.
  public var message: String
  /// The store's key, when there's one.
  public var key: String?
  /// For `locked`: who holds the lock, as its file records it.
  public var holder: LockHolder?

  /// A failure of a kind, with its message, the store's key and a lock's holder.
  public init(_ kind: Kind, _ message: String, key: String? = nil, holder: LockHolder? = nil) {
    self.kind = kind
    self.message = message
    self.key = key
    self.holder = holder
  }

  public var description: String { message }

  /// What kind of failure it is; extensible, as `WrappaError`'s codes are.
  public struct Kind: Sendable, Hashable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    /// A key or app id that breaks the rules, or a declaration that can't be.
    public static let invalid = Kind(rawValue: "invalid")
    /// The store's `store.json` records another declaration, or can't be read.
    public static let declaredOtherwise = Kind(rawValue: "declared-otherwise")
    /// The app's `launch.json` records no store of that name.
    public static let unrecorded = Kind(rawValue: "unrecorded")
    /// The store's lock link doesn't lead to the lock's file.
    public static let lockElsewhere = Kind(rawValue: "lock-elsewhere")
    /// The store has no lock file to take.
    public static let noLock = Kind(rawValue: "no-lock")
    /// No such store on the Mac.
    public static let notFound = Kind(rawValue: "not-found")
    /// Its lock is held by another, so it was left alone.
    public static let locked = Kind(rawValue: "locked")
    /// What was asked for is wrong as asked: `--retention` missing where a kept and a
    /// cache store share the key, or given where they don't (docs/cli/store.md § "wrappa store").
    public static let wrongRequest = Kind(rawValue: "wrong-request")
    /// A file operation failed.
    public static let failed = Kind(rawValue: "failed")
  }

  /// A failed system call, with `errno`'s reason.
  static func posix(_ what: String, _ path: String, code: Int32 = errno, key: String? = nil)
    -> StoreError
  {
    StoreError(.failed, "\(what) \(path): \(String(cString: strerror(code)))", key: key)
  }
}
