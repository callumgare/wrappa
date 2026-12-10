import CryptoKit
import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// The layer cache: trees as they were after a step, each by its key
/// (docs/building/layers.md § "Build layers").
///
/// `<root>/<key>/` holds `tree/` (the stage's app folder), `layer.json` (its key's inputs,
/// stage, when it was made, its size) and `used`, whose modification time is when a build
/// last used it. A layer is made in `.tmp-<pid>-<random>/`, named for the process making
/// it, and renamed into place under an exclusive lock on `.locks/<key>`; a build restoring
/// one holds a shared lock on it, which a pruner, taking it exclusively without waiting,
/// skips, as does a build keeping a layer for the same key (the layer is there already).
/// Hard links in a tree aren't kept as links: each becomes a file of its own.
package struct LayerStore: Sendable {
  /// The layer cache's folder.
  package let root: URL
  /// Makes a copy-on-write clone of a file or folder: `clonefile(2)`; a test gives one
  /// that fails, to copy as across volumes. Returns 0, or -1 with `errno` set.
  package var clone: @Sendable (String, String) -> Int32 = { clonefile($0, $1, 0) }

  package init(root: URL) {
    self.root = root
  }

  /// A layer's folder.
  func folder(_ key: String) -> URL { root.appending(path: key, directoryHint: .isDirectory) }

  /// Whether a layer is kept for a key.
  package func has(_ key: String) -> Bool {
    FileManager.default.fileExists(
      atPath: folder(key).appending(path: "layer.json").path(percentEncoded: false))
  }

  /// A layer's record, as `layer.json` holds it.
  package func record(_ key: String) -> JSONValue? {
    guard let data = try? Data(contentsOf: folder(key).appending(path: "layer.json")) else {
      return nil
    }
    return try? JSONDecoder().decode(JSONValue.self, from: data)
  }

  // MARK: Locks

  /// A lock on a layer's key: shared while a build uses it, exclusive while it's put in
  /// place or removed. Its file is removed only while held exclusively, by clearing the
  /// cache.
  package final class Lock: @unchecked Sendable {
    private var descriptor: Int32

    fileprivate init(descriptor: Int32) { self.descriptor = descriptor }

    /// Lets it go. Closing the file lets the lock go too.
    package func release() {
      guard descriptor >= 0 else { return }
      flock(descriptor, LOCK_UN)
      close(descriptor)
      descriptor = -1
    }

    deinit { release() }
  }

  /// Takes a key's lock: `LOCK_SH` or `LOCK_EX`, waiting for it, or nil when `wait` is
  /// false and another holds it.
  package func lock(_ key: String, exclusive: Bool, wait: Bool = true) throws -> Lock? {
    try lockFile(
      root.appending(path: ".locks/\(key)"), exclusive: exclusive, wait: wait)
  }

  /// Takes a lock on a file, made if it isn't there. A lock's file may be removed while
  /// it's held (``remove(_:removingLock:)``, ``removeAll()``), so a lock taken on a file
  /// that's no longer at its path is let go and taken again on the one that is: otherwise
  /// two could each hold a lock on "the" key's file, one of them on a file no one else
  /// will open.
  private func lockFile(_ file: URL, exclusive: Bool, wait: Bool) throws -> Lock? {
    let path = file.path(percentEncoded: false)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    while true {
      let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
      guard descriptor >= 0 else {
        throw LayerError("can't open the lock \(path): \(errnoText())")
      }
      var operation = exclusive ? LOCK_EX : LOCK_SH
      if !wait { operation |= LOCK_NB }
      while flock(descriptor, operation) != 0 {
        if errno == EINTR { continue }
        let failure = errno
        close(descriptor)
        if failure == EWOULDBLOCK { return nil }
        throw LayerError("can't lock \(path): \(String(cString: strerror(failure)))")
      }
      if Self.isStillAt(path, descriptor) { return Lock(descriptor: descriptor) }
      close(descriptor)
    }
  }

  /// The pruners' own lock, so one prunes at a time.
  func pruneLock(wait: Bool) throws -> Lock? {
    try lockFile(root.appending(path: ".prune.lock"), exclusive: true, wait: wait)
  }

  // MARK: Keeping and restoring

  /// What happened copying a tree: whether it was copied rather than cloned, as across
  /// volumes (docs/building/layers.md § "Build layers" - restoring clones).
  package enum Placed: Sendable {
    case cloned, copied
  }

  /// Keeps a stage's app folder as the layer for a key, put in place whole: made beside
  /// the cache, then renamed in while holding the key's lock, unless a layer for the key
  /// has appeared meanwhile, when it's thrown away. Returns how it was placed, or nil
  /// when one was there already.
  @discardableResult
  package func keep(_ app: URL, key: String, record: JSONValue) throws -> Placed? {
    guard !has(key) else {
      touch(key)
      return nil
    }
    let manager = FileManager.default
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    let making = root.appending(
      path: ".tmp-\(getpid())-\(UUID().uuidString)", directoryHint: .isDirectory)
    try manager.createDirectory(at: making, withIntermediateDirectories: true)
    defer { try? AppTree.removeTree(making) }
    let placed = try place(app, at: making.appending(path: "tree", directoryHint: .isDirectory))
    var fields = record.objectValue ?? [:]
    fields["key"] = .string(key)
    fields["size"] = .number(Double(Self.size(of: making.appending(path: "tree"))))
    fields["created"] = .string(Date().formatted(.iso8601))
    try Data(JSONValue.object(fields).jsonText.utf8).write(
      to: making.appending(path: "layer.json"))
    manager.createFile(
      atPath: making.appending(path: "used").path(percentEncoded: false), contents: nil)
    // Not waited for: a build restoring this key holds it shared for its whole run, and
    // then the layer is there already, so this copy is thrown away.
    guard let lock = try lock(key, exclusive: true, wait: false) else { return nil }
    defer { lock.release() }
    guard !has(key) else { return nil }
    // A folder left half removed under this name is moved aside first.
    let target = folder(key)
    if manager.fileExists(atPath: target.path(percentEncoded: false)) {
      try discard(target)
    }
    guard rename(making.path(percentEncoded: false), target.path(percentEncoded: false)) == 0
    else {
      throw LayerError("can't put the layer \(key) in place: \(errnoText())")
    }
    return placed
  }

  /// Restores a layer's tree as `app`, which mustn't be there yet. The caller holds the
  /// key's shared lock (``lock(_:exclusive:wait:)``), so it isn't pruned meanwhile.
  package func restore(_ key: String, to app: URL) throws -> Placed {
    let tree = folder(key).appending(path: "tree", directoryHint: .isDirectory)
    guard FileManager.default.fileExists(atPath: tree.path(percentEncoded: false)) else {
      throw LayerError("the layer \(key) isn't there to restore")
    }
    try FileManager.default.createDirectory(
      at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
    let placed = try place(tree, at: app)
    touch(key)
    return placed
  }

  /// A clone of a tree, or a copy where it can't be cloned (across volumes).
  private func place(_ source: URL, at target: URL) throws -> Placed {
    // clonefile(2) refuses a target written with a trailing slash, as it isn't there yet.
    let path = { (url: URL) in
      var text = url.path(percentEncoded: false)
      while text.count > 1, text.hasSuffix("/") { text.removeLast() }
      return text
    }
    if clone(path(source), path(target)) == 0 {
      return .cloned
    }
    let failure = errno
    guard [EXDEV, ENOTSUP, EINVAL, EPERM].contains(failure) else {
      throw LayerError(
        "can't clone \(source.path(percentEncoded: false)): \(String(cString: strerror(failure)))")
    }
    try? AppTree.removeTree(target)
    try FileManager.default.copyItem(at: source, to: target)
    return .copied
  }

  /// Marks a layer used now: its `used` file's modification time.
  package func touch(_ key: String) {
    let used = folder(key).appending(path: "used").path(percentEncoded: false)
    if utimes(used, nil) != 0 {
      FileManager.default.createFile(atPath: used, contents: nil)
    }
  }

  /// A layer's size, in logical bytes: its regular files' sizes, added up.
  static func size(of folder: URL) -> Int64 {
    var total: Int64 = 0
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: keys)
    else { return 0 }
    for case let url as URL in enumerator {
      guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
      else { continue }
      total += Int64(values.fileSize ?? 0)
    }
    return total
  }

  // MARK: Removing and pruning

  /// A layer as pruning sees it.
  package struct Entry: Sendable, Hashable {
    package var key: String
    package var lastUsed: Date
    package var size: Int64
  }

  /// Every layer kept.
  package func entries() -> [Entry] {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false)))
      ?? []
    var found: [Entry] = []
    for name in names where !name.hasPrefix(".") && has(name) {
      let used = folder(name).appending(path: "used").path(percentEncoded: false)
      let date =
        (try? FileManager.default.attributesOfItem(atPath: used))?[.modificationDate] as? Date
        ?? .distantPast
      let size = record(name)?["size"]?.numberValue.map { Int64($0) } ?? 0
      found.append(Entry(key: name, lastUsed: date, size: size))
    }
    return found
  }

  /// Removes a layer unless a build is using it: false when it's in use.
  /// With `removingLock`, its lock's file goes too, while it's held: a build that opened
  /// the old file finds no layer once it has the lock, as it looks again then.
  @discardableResult
  package func remove(_ key: String, removingLock: Bool = false) throws -> Bool {
    guard let lock = try lock(key, exclusive: true, wait: false) else { return false }
    defer { lock.release() }
    let target = folder(key)
    if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
      try discard(target)
    }
    if removingLock {
      unlink(root.appending(path: ".locks/\(key)").path(percentEncoded: false))
    }
    return true
  }

  /// Moves a folder aside, under the cache, then removes it, so no one finds it half
  /// removed.
  private func discard(_ target: URL) throws {
    let aside = root.appending(path: ".trash-\(UUID().uuidString)", directoryHint: .isDirectory)
    guard rename(target.path(percentEncoded: false), aside.path(percentEncoded: false)) == 0 else {
      throw LayerError("can't remove \(target.path(percentEncoded: false)): \(errnoText())")
    }
    // Once aside, it's gone from the cache: another process clearing leftovers may be
    // removing it too, and what's left is cleared later.
    try? AppTree.removeTree(aside)
  }

  /// Removes every layer no build is using, every lock's file no one holds, and what
  /// explains misses;
  /// returns the keys left as they're in use (docs/cli.md § "wrappa clean layers").
  @discardableResult
  package func removeAll() throws -> [String] {
    var busy: [String] = []
    for entry in entries() {
      if try remove(entry.key, removingLock: true) {
        continue
      }
      busy.append(entry.key)
    }
    try? AppTree.removeTree(root.appending(path: "slots"))
    removeLeftovers(olderThan: nil, now: Date())
    removeFreeLocks()
    return busy
  }

  /// Prunes by use: layers unused for longer than `maxAge`, then the least recently used
  /// beyond `maxSize` bytes, never one in use (docs/building/layers.md § "Build layers" -
  /// pruned by use). Returns the keys removed. One pruner runs at a time; another that
  /// finds one running returns at once, removing nothing.
  @discardableResult
  package func prune(maxAge: TimeInterval?, maxSize: Int64?, now: Date = Date()) throws
    -> [String]
  {
    guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false)),
      let lock = try pruneLock(wait: false)
    else { return [] }
    defer { lock.release() }
    var removed: [String] = []
    var kept: [Entry] = []
    for entry in entries() {
      if let maxAge, now.timeIntervalSince(entry.lastUsed) > maxAge, try remove(entry.key) {
        removed.append(entry.key)
      } else {
        kept.append(entry)
      }
    }
    if let maxSize {
      var total = kept.reduce(Int64(0)) { $0 + $1.size }
      for entry in kept.sorted(by: { $0.lastUsed < $1.lastUsed }) where total > maxSize {
        if try remove(entry.key) {
          removed.append(entry.key)
          total -= entry.size
        }
      }
    }
    removeLeftovers(olderThan: maxAge, now: now)
    return removed
  }

  /// Layers half removed, and half made by a process that's gone (one still running may
  /// be copying across volumes, however long it takes), and slot records unused for
  /// longer than `maxAge`.
  private func removeLeftovers(olderThan maxAge: TimeInterval?, now: Date) {
    let manager = FileManager.default
    let names = (try? manager.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
    for name in names where name.hasPrefix(".trash-") || Self.isAbandoned(name, now: now, in: root)
    {
      try? AppTree.removeTree(root.appending(path: name))
    }
    guard let maxAge else { return }
    let slots = root.appending(path: "slots", directoryHint: .isDirectory)
    for name in (try? manager.contentsOfDirectory(atPath: slots.path(percentEncoded: false))) ?? []
    {
      let url = slots.appending(path: name)
      let modified =
        (try? manager.attributesOfItem(atPath: url.path(percentEncoded: false)))?[
          .modificationDate] as? Date ?? now
      if now.timeIntervalSince(modified) > maxAge { try? manager.removeItem(at: url) }
    }
  }

  /// Whether a `.tmp-<pid>-<random>` folder's maker is gone. One without a pid, as an
  /// older wrappa named them, is taken as gone an hour after it was last changed.
  static func isAbandoned(_ name: String, now: Date, in root: URL) -> Bool {
    guard name.hasPrefix(".tmp-") else { return false }
    let parts = name.dropFirst(".tmp-".count).split(separator: "-", maxSplits: 1)
    if parts.count == 2, let pid = Int32(parts[0]), pid > 0 {
      return kill(pid, 0) != 0 && errno == ESRCH
    }
    let modified =
      (try? FileManager.default.attributesOfItem(
        atPath: root.appending(path: name).path(percentEncoded: false)))?[.modificationDate]
      as? Date ?? now
    return now.timeIntervalSince(modified) > 3600
  }

  // MARK: Slots

  /// The inputs last recorded for a slot: the same step of the same build
  /// (docs/building/layers.md § "Build layers" - a miss is explained).
  package func slot(_ slot: JSONValue) -> JSONValue? {
    guard let data = try? Data(contentsOf: slotFile(slot)) else { return nil }
    return try? JSONDecoder().decode(JSONValue.self, from: data)
  }

  /// Records a slot's key and its inputs.
  package func recordSlot(_ slot: JSONValue, key: String, inputs: JSONValue) {
    let file = slotFile(slot)
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let text = JSONValue.object(["key": .string(key), "inputs": inputs]).jsonText
    let temporary = file.deletingLastPathComponent().appending(
      path: ".\(UUID().uuidString)")
    guard (try? Data(text.utf8).write(to: temporary)) != nil else { return }
    if rename(temporary.path(percentEncoded: false), file.path(percentEncoded: false)) != 0 {
      try? FileManager.default.removeItem(at: temporary)
    }
  }

  private func slotFile(_ slot: JSONValue) -> URL {
    let digest = SHA256.hash(data: Data(slot.jsonText.utf8))
    let name = digest.map { String(format: "%02x", $0) }.joined()
    return root.appending(path: "slots/\(name).json")
  }
}

/// Something wrong with the layer cache.
package struct LayerError: Error, CustomStringConvertible {
  package var description: String
  package init(_ description: String) { self.description = description }
}

/// The text of `errno`.
func errnoText() -> String { String(cString: strerror(errno)) }
