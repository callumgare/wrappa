import Foundation
import Synchronization
import Testing
import WrappaTestSupport

@testable import WrappaRuntime

/// @see docs/wrapp/stores.md § "Where each lives"
@Suite struct StoreFolderTests {
  @Test func eachRetentionAndSharingHasItsFolder() throws {
    let temporary = try TemporaryRoots()
    let home = temporary.home
    let support = "\(home)/Library/Application Support"
    #expect(
      path(try temporary.location(key: "Saves", retention: .keep).folder)
        == "\(support)/com.example.drift/stores/saves")
    #expect(
      path(try temporary.location(key: "k", retention: .keep, sharedBy: .key).folder)
        == "\(support)/wrappa/stores/k")
    #expect(
      path(try temporary.location(key: "k", retention: .cache).folder)
        == "\(home)/Library/Caches/com.example.drift/stores/k")
    #expect(
      path(try temporary.location(key: "k", retention: .cache, sharedBy: .key).folder)
        == "\(home)/Library/Caches/wrappa/stores/k")
    let session = try temporary.location(key: "scratch", retention: .session, session: "b1")
    #expect(
      path(session.folder)
        == "\(temporary.roots.temporary.path(percentEncoded: false))/wrappa/sessions/b1/stores/scratch"
    )
    #expect(session.declaration.app == nil)
  }

  @Test func aSessionStoreIsNeverSharedByKey() throws {
    let temporary = try TemporaryRoots()
    #expect(throws: StoreError.self) {
      try temporary.location(key: "k", retention: .session, sharedBy: .key, session: "b1")
    }
  }

  @Test func theAppIDWrappaIsRefused() throws {
    let temporary = try TemporaryRoots()
    #expect(throws: StoreError.self) { try temporary.location(app: "wrappa", key: "k") }
    #expect(throws: StoreError.self) { try temporary.location(app: "Wrappa", key: "k") }
  }

  /// @see docs/internals/building.md § "A store's lock file" - its file is in Application Support for every retention
  @Test func lockLinksAreRelativeForKeptAndCacheStoresAndAbsoluteForSessionStores() throws {
    let temporary = try TemporaryRoots()
    let cache = try temporary.location(
      key: "dl", lock: StoreLockKey(key: "dl", sharedBy: .appBundleID))
    #expect(cache.lockLinkText == "../../../../Application Support/com.example.drift/locks/dl")
    let shared = try temporary.location(
      key: "sign-in", sharedBy: .key, lock: StoreLockKey(key: "sign-in", sharedBy: .key))
    #expect(shared.lockLinkText == "../../../../Application Support/wrappa/locks/sign-in")
    let kept = try temporary.location(
      key: "saves", retention: .keep, lock: StoreLockKey(key: "saves", sharedBy: .appBundleID))
    #expect(kept.lockLinkText == "../../locks/saves")
    let keptByKeyLock = try temporary.location(
      key: "saves", retention: .keep, lock: StoreLockKey(key: "Platform", sharedBy: .key))
    #expect(keptByKeyLock.lockLinkText == "../../../wrappa/locks/platform")
    let named = try temporary.location(
      key: "scratch", retention: .session, lock: StoreLockKey(key: "platform", sharedBy: .key),
      session: "b1")
    #expect(
      named.lockLinkText == "\(temporary.home)/Library/Application Support/wrappa/locks/platform")
    #expect(
      cache.lockLinkText.map { cache.folder.appending(path: $0) }
        .map(path) == path(cache.lockFile))
  }

  /// @see docs/internals/building.md § "A store's lock file" - a session store with --exclusive on its own has no lock file
  @Test func aSessionStoresOwnLockHasNoFileAndNoLink() throws {
    let temporary = try TemporaryRoots()
    let session = try temporary.location(
      key: "scratch", retention: .session,
      lock: StoreLockKey(key: "scratch", sharedBy: .appBundleID),
      session: "b1")
    #expect(session.lockFile == nil)
    try session.make()
    #expect(!exists(session.lockLink))
    #expect(
      !exists(temporary.roots.applicationSupport.appending(path: "com.example.drift/locks/scratch"))
    )
    #expect(session.declaration.lock == StoreLockKey(key: "scratch", sharedBy: .appBundleID))
  }

  /// @see docs/wrapp/instructions/lock.md § "LOCK" - a store shared by key has a lock shared by key
  @Test func aStoreSharedByKeyCantHaveALockSharedByApp() throws {
    let temporary = try TemporaryRoots()
    #expect(throws: StoreError.self) {
      try temporary.location(
        key: "k", sharedBy: .key, lock: StoreLockKey(key: "k", sharedBy: .appBundleID))
    }
  }

  /// @see docs/wrapp/instructions/store.md § "STORE" - it's ASCII letters, digits, `.`, `-` and `_`, and doesn't start with `.`
  @Test(arguments: ["com.example.drift.saves", "A_b-9", "x"])
  func aKeyOfAllowedCharactersIsAKey(key: String) {
    #expect(StoreKey.problem(key) == nil)
  }

  /// @see docs/wrapp/instructions/store.md § "STORE" - it's ASCII letters, digits, `.`, `-` and `_`, and doesn't start with `.`
  @Test(arguments: ["", ".hidden", "a/b", "a b", "café", "a:b", ".."])
  func anyOtherKeyIsRefused(key: String) throws {
    #expect(StoreKey.problem(key) != nil)
    let temporary = try TemporaryRoots()
    #expect(throws: StoreError.self) { try temporary.location(key: key) }
  }

  /// @see docs/wrapp/instructions/store.md § "STORE" - it's case-insensitive, and lower-cased for everything on disk
  @Test func aKeyIsLowerCasedOnDisk() throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(
      key: "Com.Example.Saves", lock: StoreLockKey(key: "Com.Example.Saves", sharedBy: .appBundleID)
    )
    #expect(location.folder.lastPathComponent == "com.example.saves")
    #expect(location.lockFile?.lastPathComponent == "com.example.saves")
    try location.make()
    let recorded = try String(contentsOf: location.declarationFile, encoding: .utf8)
    #expect(recorded.contains("\"key\": \"com.example.saves\""))
  }

  /// A home given by its real path, `/private/var/…`: the store's folder exists once
  /// made and its lock's file doesn't yet, and the link is worked out from the paths as
  /// given, not from which of them exist, so it still leads to the lock.
  /// @see docs/internals/building.md § "A store's lock file" - the link is relative, so it survives the home folder being renamed or moved
  @Test func aLockLinkFromAPrivateVarHomeLeadsToItsLock() throws {
    let temporary = try TemporaryRoots()
    let real = try #require(realpath(temporary.roots.home.path(percentEncoded: false), nil))
    defer { free(real) }
    var roots = temporary.roots
    roots.home = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    try #require(roots.home.path(percentEncoded: false).hasPrefix("/private/"))
    let location = try StoreLocation(
      app: "com.example.drift", key: "dl", retention: .cache, sharedBy: .appBundleID,
      lock: StoreLockKey(key: "dl", sharedBy: .appBundleID), roots: roots, session: nil)
    try location.prepare()
    #expect(location.lockLinkText == "../../../../Application Support/com.example.drift/locks/dl")
    guard
      case .taken(let lock) = try StoreLock.tryTake(
        for: location, holder: .build("com.example.drift"))
    else {
      Issue.record("the lock wasn't taken")
      return
    }
    lock.release()
    try location.complete()
  }
}

/// @see docs/internals/building.md § "A store's folder" - store.json records the declaration
@Suite struct StoreDeclarationTests {
  @Test func makingWritesStoreJSONAndContents() throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(key: "dl")
    try location.make()
    #expect(exists(location.contents))
    let text = try String(contentsOf: location.declarationFile, encoding: .utf8)
    #expect(
      text
        == "{\"format\": \"wrappa-store/1\", \"key\": \"dl\", \"retention\": \"cache\", \"shared-by\": \"app-bundle-id\", \"app\": \"com.example.drift\", \"lock\": null}\n"
    )
    #expect(!exists(location.lockLink))
  }

  /// @see docs/internals/building.md § "A store's lock file" - a maker that finds one already written reads it and compares
  @Test func aStoreMadeAgainTheSameWayIsUsedAsItIs() throws {
    let temporary = try TemporaryRoots()
    let location = try temporary.location(key: "dl")
    try location.make()
    try "kept".write(
      to: location.contents.appending(path: "a.txt"), atomically: true, encoding: .utf8)
    let before = try Data(contentsOf: location.declarationFile)
    try location.make()
    try location.checkDeclaration()
    #expect(try Data(contentsOf: location.declarationFile) == before)
    #expect(
      try String(contentsOf: location.contents.appending(path: "a.txt"), encoding: .utf8) == "kept")
  }

  /// @see docs/wrapp/instructions/store.md § "STORE" - one declared otherwise later (another retention, sharing or lock) is refused, naming both
  @Test func aStoreDeclaredOtherwiseIsRefusedAndGetsNoLink() throws {
    let temporary = try TemporaryRoots()
    try temporary.location(key: "dl").make()
    let locked = try temporary.location(
      key: "dl", lock: StoreLockKey(key: "dl", sharedBy: .appBundleID))
    let error = try #require(throws: StoreError.self) { try locked.prepare() }
    #expect(error.kind == .declaredOtherwise)
    #expect(error.message.contains("dl"))
    #expect(error.message.contains("no lock"))
    #expect(error.message.contains("the lock dl shared by app-bundle-id"))
    #expect(!exists(locked.lockLink))
    #expect(throws: StoreError.self) { try locked.checkDeclaration() }
  }

  /// @see docs/wrapp/instructions/store.md § "STORE" - --exclusive and an --exclusive=<lock> whose LOCK has the store's own key and sharing are the same declaration
  @Test func aStoresOwnLockAndANamedLockWithItsKeyAreOneDeclaration() throws {
    let temporary = try TemporaryRoots()
    try temporary.location(key: "dl", lock: StoreLockKey(key: "dl", sharedBy: .appBundleID)).make()
    try temporary.location(key: "DL", lock: StoreLockKey(key: "Dl", sharedBy: .appBundleID))
      .checkDeclaration()
  }

  /// @see docs/internals/building.md § "A store's folder" - each app with a store is indexed
  @Test func aStoreSharedByAppIndexesTheApp() throws {
    let temporary = try TemporaryRoots()
    let index = temporary.roots.applicationSupport.appending(path: "wrappa/apps")
    try temporary.location(key: "shared", sharedBy: .key).make()
    #expect(!exists(index.appending(path: "com.example.drift")))
    try temporary.location(key: "dl").make()
    #expect(try Data(contentsOf: index.appending(path: "com.example.drift")).isEmpty)
    #expect(StoreCatalog.indexedApps(roots: temporary.roots) == ["com.example.drift"])
  }

  /// @see docs/own-launcher.md § "WrappaRuntime" - StoreLocation(app:named:) finds only a recorded store
  @Test func aStoreIsFoundByItsNameInTheAppsLaunchJSON() throws {
    let temporary = try TemporaryRoots()
    let app = temporary.base.appending(path: "Drift.app")
    let resources = app.appending(path: "Contents/Resources/wrappa")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let plist = try PropertyListSerialization.data(
      fromPropertyList: ["CFBundleIdentifier": "com.example.drift"], format: .xml, options: 0)
    try plist.write(to: app.appending(path: "Contents/Info.plist"))
    try Data(
      """
      {"stores": [{"names": ["platform::sign-in"], "key": "com.example.platform.sign-in.alice",
        "retention": "cache", "shared-by": "key",
        "lock": {"key": "com.example.platform.sign-in.alice", "shared-by": "key"}}]}
      """.utf8
    ).write(to: resources.appending(path: "launch.json"))
    let found = try StoreLocation(app: app, named: "platform::sign-in", roots: temporary.roots)
    #expect(
      path(found.folder)
        == "\(temporary.home)/Library/Caches/wrappa/stores/com.example.platform.sign-in.alice")
    #expect(found.declaration.lock?.sharedBy == .key)
    let error = try #require(throws: StoreError.self) {
      try StoreLocation(app: app, named: "saves", roots: temporary.roots)
    }
    #expect(error.kind == .unrecorded)
    #expect(error.message.contains("saves"))
  }
}
