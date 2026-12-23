import Foundation
import Synchronization
import Testing
import WrappaTestSupport

@testable import WrappaRuntime

/// @see docs/internals/building.md § "A store's lock file"
@Suite(.serialized) struct StoreLockTests {
  func lockedStore(_ temporary: borrowing TemporaryRoots) throws -> StoreLocation {
    try temporary.location(
      key: "sign-in", sharedBy: .key, lock: StoreLockKey(key: "sign-in", sharedBy: .key))
  }

  /// @see docs/internals/building.md § "A store's lock file" - taken, write the holder into it
  @Test func takingALockWritesTheHolderAndReleasingLetsAnotherTakeIt() async throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.prepare()
    guard
      case .taken(let lock) = try StoreLock.tryTake(
        for: location, holder: .build("com.example.drift"))
    else {
      Issue.record("not taken")
      return
    }
    try location.complete()
    let holder = LockHolder.read(try Data(contentsOf: try #require(location.lockFile)))
    #expect(holder?.kind == .build)
    #expect(holder?.app == "com.example.drift")
    #expect(holder?.pid == getpid())
    #expect(StoreLock.state(of: location) == LockState(held: true, holder: holder))
    // The same process's second open file is refused too: flock is per open file.
    guard case .refused(let seen) = try StoreLock.tryTake(for: location, holder: .app("x")) else {
      Issue.record("taken twice")
      return
    }
    #expect(seen == holder)
    lock.release()
    lock.release()
    #expect(await stateOnceFree(location) == LockState(held: false, holder: nil))
    guard case .taken(let again) = try StoreLock.tryTake(for: location, holder: .app("x")) else {
      Issue.record("not taken after release")
      return
    }
    again.release()
    #expect(exists(try #require(location.lockFile)))
  }

  /// @see docs/internals/building.md § "A store's lock file" - to hold it, keep the file open, with close-on-exec set
  @Test func aHeldLocksFileIsCloseOnExec() async throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    let lock = try await StoreLock.take(for: location, holder: .build("com.example.drift"))
    defer { lock.release() }
    #expect(lock.isCloseOnExec)
  }

  /// @see docs/internals/building.md § "A store's lock file" - refused, read the holder
  @Test func aLockHeldByAnotherProcessIsRefusedNamingItsHolder() async throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.prepare()
    let held = try await HeldLock(try #require(location.lockFile), app: "com.example.game2")
    defer { held.stop() }
    guard case .refused(let holder) = try StoreLock.tryTake(for: location, holder: .build("x"))
    else {
      Issue.record("taken while another process holds it")
      return
    }
    #expect(holder?.kind == .app)
    #expect(holder?.app == "com.example.game2")
    #expect(holder?.pid == held.process.processIdentifier)
    #expect(StoreLock.state(of: location)?.held == true)
  }

  /// @see docs/internals/building.md § "A store's lock file" - try again each second, until the lock wait ends
  @Test(.timeLimit(.minutes(1))) func takingWaitsUntilTheHolderLetsGo() async throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.prepare()
    let held = try await HeldLock(
      try #require(location.lockFile), app: "com.example.game2", for: "1s")
    defer { held.stop() }
    let waited = Mutex<[LockHolder?]>([])
    let lock = try await StoreLock.take(
      for: location, holder: .build("com.example.drift"), wait: .seconds(10)
    ) { holder in waited.withLock { $0.append(holder) } }
    defer { lock.release() }
    let reports = waited.withLock { $0 }
    #expect(reports.count == 1)
    #expect(reports.first??.app == "com.example.game2")
    let holder = LockHolder.read(try Data(contentsOf: try #require(location.lockFile)))
    #expect(holder?.kind == .build)
  }

  /// @see docs/wrapp/stores.md § "How a lock is held" - fails after the lock wait, naming who held it
  @Test(.timeLimit(.minutes(1))) func takingFailsAfterTheWaitNamingTheHolder() async throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.prepare()
    let held = try await HeldLock(try #require(location.lockFile), app: "com.example.game2")
    defer { held.stop() }
    let start = ContinuousClock.now
    let error = try await #require(throws: LockTimedOut.self) {
      try await StoreLock.take(for: location, holder: .build("x"), wait: .milliseconds(1500))
    }
    #expect(ContinuousClock.now - start >= .milliseconds(1500))
    #expect(error.holder?.app == "com.example.game2")
    #expect(error.description.contains("com.example.game2"))
  }

  /// @see docs/internals/building.md § "A store's lock file" - its fstat device and inode must match a stat of the lock's file, or taking it fails, naming both
  @Test func aLinkLeadingElsewhereIsRefused() throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.prepare()
    let elsewhere = temporary.base.appending(path: "elsewhere")
    FileManager.default.createFile(atPath: elsewhere.path(percentEncoded: false), contents: nil)
    try FileManager.default.removeItem(at: location.lockLink)
    try FileManager.default.createSymbolicLink(at: location.lockLink, withDestinationURL: elsewhere)
    let error = try #require(throws: StoreError.self) {
      try StoreLock.tryTake(for: location, holder: .build("x"))
    }
    #expect(error.kind == .lockElsewhere)
    #expect(error.message.contains(location.lockLink.path(percentEncoded: false)))
    #expect(error.message.contains(try #require(location.lockFile).path(percentEncoded: false)))
  }

  /// @see docs/internals/building.md § "A store's lock file" - a holder that took the lock after waiting checks the store again, and makes it if it's gone
  @Test func aStoreRemovedMeanwhileIsMadeAgain() throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.prepare()
    try FileManager.default.removeItem(at: location.folder)
    guard case .taken(let lock) = try StoreLock.tryTake(for: location, holder: .build("x")) else {
      Issue.record("not taken")
      return
    }
    defer { lock.release() }
    try location.complete()
    #expect(linkText(location.lockLink) == location.lockLinkText)
    #expect(exists(location.contents))
    try location.checkDeclaration()
  }
}

/// @see docs/internals/building.md § "A store's lock file" - the holder
@Suite(.serialized) struct LockHolderTests {
  func lockedStore(_ temporary: borrowing TemporaryRoots) throws -> StoreLocation {
    try temporary.location(
      key: "dl", lock: StoreLockKey(key: "dl", sharedBy: .appBundleID))
  }

  /// @see docs/internals/building.md § "A store's lock file" - since written as RFC 3339 does
  @Test func sinceIsWrittenAsRFC3339Does() throws {
    let since = LockHolder.build("com.example.drift").since
    let pattern = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$/
    #expect(since.wholeMatch(of: pattern) != nil, "\(since)")
  }

  /// @see docs/internals/building.md § "A store's lock file" - something that takes the lock only for a moment, to read or remove the store, empties the file rather than writing one
  @Test func listingAFreeLockEmptiesAStaleHolder() throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.make()
    let file = try #require(location.lockFile)
    try Data(LockHolder(pid: 1, kind: .app, app: "gone", since: "").jsonText.utf8).write(to: file)
    #expect(StoreLock.state(of: location) == LockState(held: false, holder: nil))
    #expect(try Data(contentsOf: file).isEmpty)
  }

  /// @see docs/internals/building.md § "A store's lock file" - something that takes the lock only for a moment, to read or remove the store, empties the file rather than writing one
  @Test func removingAStoreEmptiesItsLocksHolder() throws {
    let temporary = try TemporaryRoots()
    let location = try lockedStore(temporary)
    try location.make()
    let file = try #require(location.lockFile)
    try Data(LockHolder(pid: 1, kind: .app, app: "gone", since: "").jsonText.utf8).write(to: file)
    try location.remove()
    #expect(try Data(contentsOf: file).isEmpty)
  }
}
