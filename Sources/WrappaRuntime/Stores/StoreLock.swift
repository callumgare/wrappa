import Foundation
import Synchronization

/// Who holds a lock, as its file records it: only a description, as the lock is the
/// `flock` (docs/internals/building.md § "A store's lock file").
public struct LockHolder: Codable, Sendable, Hashable {
  /// The process holding the open file.
  public var pid: Int32
  /// A build or an app running.
  public var kind: Kind
  /// The app being built, for a build; the app running, for a launch.
  public var app: String
  /// The app's name, when the holder knows it.
  public var name: String?
  /// When it was taken, ISO 8601, as written.
  public var since: String

  /// A holder as written in a lock's file.
  public init(pid: Int32, kind: Kind, app: String, name: String? = nil, since: String) {
    self.pid = pid
    self.kind = kind
    self.app = app
    self.name = name
    self.since = since
  }

  /// This process, a build of an app.
  public static func build(_ app: String, name: String? = nil) -> LockHolder {
    LockHolder(pid: getpid(), kind: .build, app: app, name: name, since: now())
  }

  /// This process, an app running.
  public static func app(_ app: String, name: String? = nil) -> LockHolder {
    LockHolder(pid: getpid(), kind: .app, app: app, name: name, since: now())
  }

  /// Now, as RFC 3339 writes a time: ISO 8601 with its offset as `+11:00` (or `Z`).
  package static func now() -> String {
    Date().formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current))
  }

  /// `build` or `app`; extensible, so a holder of a kind written later is still read.
  public struct Kind: Codable, Sendable, Hashable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: Decoder) throws {
      rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: Encoder) throws {
      var container = encoder.singleValueContainer()
      try container.encode(rawValue)
    }
    public var description: String { rawValue }

    /// The builder, building an app.
    public static let build = Kind(rawValue: "build")
    /// A launch, the app running.
    public static let app = Kind(rawValue: "app")
  }

  /// The holder as the lock's file holds it (docs/internals/building.md § "A store's lock file").
  package var jsonText: String {
    let named = name.map { ", \"name\": \(jsonString($0))" } ?? ""
    return
      "{\"pid\": \(pid), \"kind\": \(jsonString(kind.rawValue)), \"app\": \(jsonString(app))\(named), \"since\": \(jsonString(since))}\n"
  }

  /// The holder a lock's file records, or nil when it holds none that can be read.
  package static func read(_ data: Data) -> LockHolder? {
    guard
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let pid = (object["pid"] as? NSNumber)?.int32Value,
      let kind = object["kind"] as? String, let app = object["app"] as? String
    else { return nil }
    return LockHolder(
      pid: pid, kind: Kind(rawValue: kind), app: app, name: object["name"] as? String,
      since: object["since"] as? String ?? "")
  }

  /// The holder in words: `app com.example.drift (pid 4182, since …)`.
  public var summary: String {
    "\(kind.rawValue) \(app) (pid \(pid)\(since.isEmpty ? "" : ", since \(since)"))"
  }
}

/// Whether a lock is held, and by whom, read without keeping it.
public struct LockState: Sendable, Hashable {
  /// Whether it's held.
  public var held: Bool
  /// As the lock's file records it; nil when it isn't held, or records none.
  public var holder: LockHolder?

  /// A lock's state, as read.
  public init(held: Bool, holder: LockHolder?) {
    self.held = held
    self.holder = holder
  }
}

/// A lock's wait ended with another still holding it.
public struct LockTimedOut: Error, Sendable, CustomStringConvertible {
  /// Who held it when the wait ended, as its file recorded it.
  public var holder: LockHolder?
  /// The store whose lock it is.
  public var location: StoreLocation
  /// How long it was waited for.
  public var wait: Duration

  public var description: String {
    let lock = location.declaration.lock.map { "\($0.key) (shared by \($0.sharedBy.rawValue))" }
    return
      "the lock \(lock ?? location.key) of the store \(location.key) wasn't free within \(wait): \(holder.map { "held by \($0.summary)" } ?? "held by another")"
  }
}

/// A store's lock, held: its file open and `flock`ed, with close-on-exec set, until
/// `release()` (docs/internals/building.md § "A store's lock file"). Never an `fcntl` lock,
/// and the lock's file is never removed.
public final class StoreLock: Sendable {
  /// The lock's file.
  public let file: URL
  /// The lock's key and sharing.
  public let key: StoreLockKey
  private let descriptor: Mutex<Int32>

  init(file: URL, key: StoreLockKey, descriptor: Int32) {
    self.file = file
    self.key = key
    self.descriptor = Mutex(descriptor)
  }

  deinit {
    release()
  }

  /// Releases the lock, closing its file. Releasing it again does nothing.
  public func release() {
    descriptor.withLock { descriptor in
      if descriptor >= 0 {
        close(descriptor)
        descriptor = -1
      }
    }
  }

  /// Whether it's still held by this.
  public var isHeld: Bool { descriptor.withLock { $0 >= 0 } }

  /// Whether its open file has close-on-exec set, so a program started while it's held
  /// doesn't inherit it.
  package var isCloseOnExec: Bool {
    descriptor.withLock { $0 >= 0 && fcntl($0, F_GETFD) & FD_CLOEXEC != 0 }
  }

  /// What trying to take a lock once gave.
  public enum TakeResult: Sendable {
    case taken(StoreLock)
    /// Another holds it; its holder, as the file records it, if it records one.
    case refused(holder: LockHolder?)
  }

  /// Tries once to take a store's lock: opens `<store>/lock` (made if it's missing, mode
  /// `0644`, following the link; the store's folder and link are made first if they're
  /// gone), checks it's the lock's file, then `flock(LOCK_EX | LOCK_NB)`. Taken, the
  /// holder is written over the file's contents, its `since` now.
  public static func tryTake(for location: StoreLocation, holder: LockHolder) throws
    -> TakeResult
  {
    guard let lockFile = location.lockFile, let lock = location.declaration.lock else {
      throw StoreError(
        .noLock, "the store \(location.key) has no lock file to take", key: location.key)
    }
    let link = location.lockLink.path(percentEncoded: false)
    for _ in 0..<StoreLocation.attempts {
      var info = stat()
      if lstat(link, &info) != 0 {
        guard StoreLocation.vanished(errno) else { throw StoreError.posix("couldn't read", link) }
        try location.prepare()
      }
      let descriptor = open(link, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
      if descriptor < 0 {
        if StoreLocation.vanished(errno) { continue }
        throw StoreError.posix("couldn't open the lock", link, key: location.key)
      }
      switch try attempt(descriptor, link: link, expected: lockFile, key: location.key) {
      case .free:
        var written = holder
        written.since = LockHolder.now()
        write(holder: written, to: descriptor)
        return .taken(StoreLock(file: lockFile, key: lock, descriptor: descriptor))
      case .held(let holder):
        return .refused(holder: holder)
      }
    }
    throw StoreError(
      .failed, "the store \(location.key)'s folder kept vanishing while its lock was taken",
      key: location.key)
  }

  /// Tries once to take a store's lock for a moment, to read or change what's in a store
  /// that's there without being its holder (a tool's `--remove`, or an audit): opens
  /// `<store>/lock` (the lock's file made if it's missing, mode `0644`, following the
  /// link), checks it's the lock's file by its device and inode, then
  /// `flock(LOCK_EX | LOCK_NB)`. Taken, the file's holder is emptied rather than one
  /// written, so a taker refused meanwhile isn't told of a holder that's gone. Nothing of
  /// the store is made: a link that's missing, or leads where no file can be made, fails,
  /// naming it. Release it as soon as the moment's work is done.
  ///
  /// docs/internals/building.md § "A store's lock file" - something that takes the lock
  /// only for a moment
  public static func tryTakeForAMoment(for location: StoreLocation) throws -> TakeResult {
    guard let lockFile = location.lockFile, let lock = location.declaration.lock else {
      throw StoreError(
        .noLock, "the store \(location.key) has no lock file to take", key: location.key)
    }
    let link = location.lockLink.path(percentEncoded: false)
    var info = stat()
    guard lstat(link, &info) == 0 else {
      throw StoreError.posix(
        "the store \(location.key)'s lock isn't taken, as its link can't be read:", link,
        key: location.key)
    }
    let descriptor = open(link, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else {
      throw StoreError.posix(
        "the store \(location.key)'s lock isn't taken, as it can't be opened:", link,
        key: location.key)
    }
    switch try attempt(descriptor, link: link, expected: lockFile, key: location.key) {
    case .free:
      clearHolder(descriptor)
      return .taken(StoreLock(file: lockFile, key: lock, descriptor: descriptor))
    case .held(let holder):
      return .refused(holder: holder)
    }
  }

  /// Takes a store's lock, trying again each second while another holds it: `onWaiting`
  /// is told the holder at the first refusal, and after `wait` (nil: never) it fails with
  /// `LockTimedOut`, naming the holder.
  public static func take(
    for location: StoreLocation, holder: LockHolder, wait: Duration? = nil,
    onWaiting: @Sendable (LockHolder?) -> Void = { _ in }
  ) async throws -> StoreLock {
    let clock = ContinuousClock()
    let start = clock.now
    var waiting = false
    while true {
      switch try tryTake(for: location, holder: holder) {
      case .taken(let lock):
        return lock
      case .refused(let current):
        if !waiting {
          waiting = true
          onWaiting(current)
        }
        var pause = Duration.seconds(1)
        if let wait {
          let left = wait - (clock.now - start)
          if left <= .zero {
            throw LockTimedOut(holder: current, location: location, wait: wait)
          }
          pause = min(pause, left)
        }
        try await Task.sleep(for: pause)
      }
    }
  }

  /// Whether a store's lock is held, and by whom, read without keeping it (a shared
  /// `flock` taken and let go at once); nil for a store without a lock file.
  public static func state(of location: StoreLocation) -> LockState? {
    guard location.lockFile != nil else { return nil }
    return state(link: location.lockLink)
  }

  /// Whether the lock a store's link leads to is held. A link leading nowhere is a lock
  /// nobody holds.
  package static func state(link: URL) -> LockState {
    let path = link.path(percentEncoded: false)
    var descriptor = open(path, O_RDWR | O_CLOEXEC)
    if descriptor < 0 { descriptor = open(path, O_RDONLY | O_CLOEXEC) }
    guard descriptor >= 0 else { return LockState(held: false, holder: nil) }
    defer { close(descriptor) }
    if flock(descriptor, LOCK_SH | LOCK_NB) == 0 {
      // Nobody holds it, so a holder written in it is stale: it's emptied, so one refused
      // while this reads it isn't told of a holder that's gone.
      clearHolder(descriptor)
      flock(descriptor, LOCK_UN)
      return LockState(held: false, holder: nil)
    }
    return LockState(held: true, holder: readHolder(descriptor))
  }

  /// What one `flock` attempt on an open lock file found.
  enum Attempt {
    case free
    case held(LockHolder?)
  }

  /// Checks an open file is the lock's file, by its device and inode, then tries
  /// `flock(LOCK_EX | LOCK_NB)`. Refused, the file is closed. Free, the caller keeps it.
  static func attempt(_ descriptor: Int32, link: String, expected: URL?, key: String) throws
    -> Attempt
  {
    if let expected {
      let path = expected.path(percentEncoded: false)
      var opened = stat()
      var real = stat()
      guard fstat(descriptor, &opened) == 0, stat(path, &real) == 0,
        opened.st_dev == real.st_dev, opened.st_ino == real.st_ino
      else {
        close(descriptor)
        throw StoreError(
          .lockElsewhere,
          "the store \(key)'s lock link, \(link), doesn't lead to its lock's file, \(path): a link on the way leads elsewhere, so it isn't taken",
          key: key)
      }
    }
    if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
      return .free
    }
    let code = errno
    let holder = readHolder(descriptor)
    close(descriptor)
    guard code == EWOULDBLOCK else {
      throw StoreError.posix("couldn't lock", link, code: code, key: key)
    }
    return .held(holder)
  }

  /// Writes the holder over the file's contents.
  package static func write(holder: LockHolder, to descriptor: Int32) {
    let bytes = Array(holder.jsonText.utf8)
    ftruncate(descriptor, 0)
    _ = pwrite(descriptor, bytes, bytes.count, 0)
  }

  /// Empties the file's holder, for something that takes the lock only briefly, to read
  /// or remove the store, and isn't a holder to name: one refused meanwhile reads none
  /// rather than one that's gone (docs/internals/building.md § "A store's lock file").
  static func clearHolder(_ descriptor: Int32) {
    _ = ftruncate(descriptor, 0)
  }

  /// The holder an open lock file records.
  package static func readHolder(_ descriptor: Int32) -> LockHolder? {
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    let count = pread(descriptor, &buffer, buffer.count, 0)
    guard count > 0 else { return nil }
    return LockHolder.read(Data(buffer[0..<count]))
  }
}
