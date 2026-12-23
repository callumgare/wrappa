import Foundation
import Synchronization
import Testing
import WrappaTestSupport

@testable import WrappaRuntime

/// @see docs/internals/building.md § "A store's lock file" - to remove a store: take its lock, rename the store's folder aside, release the lock, then delete what was renamed
@Suite(.serialized) struct StoreRemovalTests {
  @Test func removingAStoreLeavesItsLockFile() throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(
      key: "saves", retention: .keep, lock: StoreLockKey(key: "saves", sharedBy: .appBundleID))
    try location.make()
    try location.remove()
    #expect(!exists(location.folder))
    #expect(exists(try #require(location.lockFile)))
    let siblings = try FileManager.default.contentsOfDirectory(
      atPath: location.folder.deletingLastPathComponent().path(percentEncoded: false))
    #expect(siblings.isEmpty)
  }

  /// @see docs/wrapp/stores.md § "Where each lives" - a store whose lock is held is left alone
  @Test func aStoreWhoseLockIsHeldIsLeftAlone() async throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(
      key: "sign-in", sharedBy: .key, lock: StoreLockKey(key: "sign-in", sharedBy: .key))
    try location.make()
    let held = try await HeldLock(try #require(location.lockFile), app: "com.example.game2")
    defer { held.stop() }
    let error = try #require(throws: StoreError.self) { try location.remove() }
    #expect(error.kind == .locked)
    #expect(error.message.contains("com.example.game2"))
    #expect(error.message.contains("\(held.process.processIdentifier)"))
    #expect(exists(location.contents))
  }

  /// @see docs/wrapp/stores.md § "Where each lives" - one without --exclusive, having no lock, is removed even while something uses it
  @Test func aStoreWithoutALockIsRemovedRegardless() throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(key: "dl")
    try location.make()
    try location.remove()
    #expect(!exists(location.folder))
  }

  /// @see docs/internals/building.md § "A store's lock file" - trying again if a folder vanishes (ENOENT) while a remove runs
  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aRemoveRacingAMakeLeavesAConsistentStore(locked: Bool) async throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(
      key: "dl", lock: locked ? StoreLockKey(key: "dl", sharedBy: .appBundleID) : nil)
    for _ in 0..<50 {
      async let made: Void = Task.detached {
        try location.prepare()
        if locked {
          let lock = try await StoreLock.take(
            for: location, holder: .build("x"), wait: .seconds(10))
          defer { lock.release() }
          try location.complete()
        } else {
          try location.complete()
        }
      }.value
      async let removed: Void = Task.detached {
        for _ in 0..<50 {
          do {
            try location.remove()
            return
          } catch let error as StoreError where error.kind == .locked {
            try await Task.sleep(for: .milliseconds(1))
          }
        }
      }.value
      try await made
      try await removed
      let stores = location.folder.deletingLastPathComponent()
      let left = try FileManager.default.contentsOfDirectory(
        atPath: stores.path(percentEncoded: false))
      #expect(left.allSatisfy { !$0.hasPrefix(".removing-") }, "\(left)")
      if exists(location.folder) {
        // Made after the remove, or the remove came first: whole either way.
        #expect(exists(location.contents))
        try location.checkDeclaration()
        #expect(exists(location.declarationFile))
        #expect(linkText(location.lockLink) == location.lockLinkText)
      }
      // Both have let go, but a flock can outlast its file's close for a few
      // milliseconds (seen at 8-12 ms, with no descriptor of it open in any process, while
      // other tests start processes: a child has the open file until its exec closes
      // it): tried again briefly.
      try await removeRetrying(location)
    }
  }
}

/// @see docs/internals/building.md § "A store's folder" - wrappa store list reads the index, then those apps' stores/, and never looks through other apps' folders
@Suite struct StoreCatalogTests {
  @Test func listingFindsIndexedAppsAndSharedStoresOnly() throws {
    let temporary = try TemporaryRoots()
    let kept = try temporary.location(key: "saves", retention: .keep)
    try kept.make()
    try Data("12345".utf8).write(to: kept.contents.appending(path: "slot1"))
    try temporary.location(
      key: "token", sharedBy: .key, lock: StoreLockKey(key: "token", sharedBy: .key)
    )
    .make()
    try temporary.location(key: "scratch", retention: .session, session: "b1").make()
    // Another app's folder, not in the index.
    let hidden = temporary.roots.applicationSupport.appending(
      path: "com.example.hidden/stores/x/contents")
    try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
    let entries = try StoreCatalog.list(roots: temporary.roots)
    #expect(entries.map(\.key) == ["saves", "token"])
    let saves = try #require(entries.first)
    #expect(saves.app == "com.example.drift")
    #expect(saves.retention == .keep)
    #expect(saves.lock == nil)
    let declaration = try Data(contentsOf: kept.declarationFile)
    #expect(saves.size == Int64(5 + declaration.count))
    let token = try #require(entries.last)
    #expect(token.app == nil)
    #expect(token.sharedBy == .key)
    #expect(token.lock == LockState(held: false, holder: nil))
  }

  /// @see docs/cli/store.md § "wrappa store" - --retention is needed only when a kept store and a cache store have the same key
  @Test func retentionIsNeededOnlyWhenAKeptAndACacheStoreShareTheKey() throws {
    let temporary = try TemporaryRoots()
    try temporary.location(key: "k", retention: .keep).make()
    #expect(
      throws: StoreError.self,
      performing: {
        try StoreCatalog.remove(
          key: "k", whose: .app("com.example.drift"), retention: .keep, roots: temporary.roots)
      })
    try temporary.location(key: "k", retention: .cache).make()
    let missing = try #require(throws: StoreError.self) {
      try StoreCatalog.remove(
        key: "k", whose: .app("com.example.drift"), retention: nil, roots: temporary.roots)
    }
    #expect(missing.kind == .wrongRequest)
    try StoreCatalog.remove(
      key: "K", whose: .app("com.example.drift"), retention: .cache, roots: temporary.roots)
    #expect(try StoreCatalog.list(roots: temporary.roots).map(\.retention) == [.keep])
    let notFound = try #require(throws: StoreError.self) {
      try StoreCatalog.remove(key: "k", whose: .shared, retention: nil, roots: temporary.roots)
    }
    #expect(notFound.kind == .notFound)
  }
}

/// Removes a store, trying again while its lock is held, for up to a backstop as long as a
/// loaded Mac may need.
func removeRetrying(_ location: StoreLocation) async throws {
  let start = ContinuousClock.now
  while true {
    do {
      try location.remove()
      return
    } catch let error as StoreError where error.kind == .locked {
      if ContinuousClock.now - start > .seconds(60) { throw error }
      try await Task.sleep(for: .milliseconds(5))
    }
  }
}

/// @see docs/internals/building.md § "A store's lock file" - its fstat device and inode must match a stat of the lock's file, worked out from the lock's key and sharing, or taking it fails, naming both
@Suite struct StoreRemovalLinkTests {
  /// A store with no store.json (a maker stopped before writing it) whose link leads to
  /// another file than its lock's is left alone, as one with a store.json is.
  @Test func aLinkLeadingElsewhereIsRefusedWithoutStoreJSON() throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(
      key: "dl", lock: StoreLockKey(key: "dl", sharedBy: .appBundleID))
    try location.prepare()
    #expect(!exists(location.declarationFile))
    // The link leads to a file named as the lock's, in another folder.
    let elsewhere = temporary.base.appending(path: "elsewhere/locks", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    FileManager.default.createFile(
      atPath: elsewhere.appending(path: "dl").path(percentEncoded: false), contents: nil)
    try FileManager.default.removeItem(at: location.lockLink)
    try FileManager.default.createSymbolicLink(
      at: location.lockLink, withDestinationURL: elsewhere.appending(path: "dl"))
    // Found by its folder, as wrappa store remove finds it, with no declaration to go by.
    let error = try #require(throws: StoreError.self) {
      try StoreCatalog.removeFolder(
        location.folder, key: "dl", app: "com.example.drift", roots: temporary.roots)
    }
    #expect(error.kind == .lockElsewhere)
    #expect(exists(location.folder))
  }
}
