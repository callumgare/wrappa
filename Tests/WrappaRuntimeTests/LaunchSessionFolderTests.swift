// M4c's session tests, written before the API they test (see Tests/WrappaTests/PendingFixtures.swift):
// `StoreLocation`'s `session: SessionOwner?` (`.build(id)`, `.launch(id)`) and
// `LaunchSessionFolder`. The names are the M4 plan's; the implementer may adjust a call to
// the API as built, never an expectation. Take the `#if` off as M4c lands.
#if M4C_PENDING
  import Foundation
  import Testing
  import WrappaTestSupport

  @testable import WrappaRuntime

  /// @see docs/wrappfile/stores.md § "Where each lives" - a build's session stores are in wrappa's folder, a launch's in the app's
  @Suite struct SessionPathTests {
    @Test func aBuildsSessionStoreIsInWrappasFolder() throws {
      let temporary = try TemporaryRoots()
      let location = try StoreLocation(
        app: "com.example.drift", key: "Scratch", retention: .session, sharedBy: .appBundleID,
        lock: nil, roots: temporary.roots, session: .build("build-1"))
      #expect(
        path(location.folder)
          == path(
            temporary.roots.temporary.appending(path: "wrappa/sessions/build-1/stores/scratch")))
      // A build's session store has no app id.
      #expect(location.declaration.app == nil)
    }

    @Test func aLaunchsSessionStoreIsInTheAppsFolder() throws {
      let temporary = try TemporaryRoots()
      let session = UUID().uuidString
      let location = try StoreLocation(
        app: "com.example.drift", key: "Scratch", retention: .session, sharedBy: .appBundleID,
        lock: nil, roots: temporary.roots, session: .launch(session))
      #expect(
        path(location.folder)
          == path(
            temporary.roots.temporary.appending(
              path: "com.example.drift/sessions/\(session)/stores/scratch")))
    }

    /// @see docs/wrappfile/stores.md § "How a lock is held" - a session store with --exclusive on its own has no lock file
    @Test func aLaunchsSessionStoreWithItsOwnLockHasNoLockFile() throws {
      let temporary = try TemporaryRoots()
      let location = try StoreLocation(
        app: "com.example.drift", key: "scratch", retention: .session, sharedBy: .appBundleID,
        lock: StoreLockKey(key: "scratch", sharedBy: .appBundleID), roots: temporary.roots,
        session: .launch(UUID().uuidString))
      #expect(location.lockFile == nil)
    }

    @Test func aSessionStoreNeedsItsSession() throws {
      let temporary = try TemporaryRoots()
      #expect(throws: StoreError.self) {
        try StoreLocation(
          app: "com.example.drift", key: "scratch", retention: .session, sharedBy: .appBundleID,
          lock: nil, roots: temporary.roots, session: nil)
      }
    }
  }

  /// @see docs/wrappfile/stores.md § "Where each lives" - a launch's session: its folder, $TMPDIR/<app id>/sessions/<session>/, holds session.lock, which the launcher holds with flock while the launch runs
  @Suite struct LaunchSessionFolderTests {
    func sessions(_ temporary: borrowing TemporaryRoots) -> URL {
      temporary.roots.temporary.appending(
        path: "com.example.drift/sessions", directoryHint: .isDirectory)
    }

    /// Whether another open file description can take the file's `flock`: a lock this
    /// process holds through the session's own descriptor refuses it.
    func isFree(_ file: URL) -> Bool {
      let descriptor = open(file.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
      guard descriptor >= 0 else { return true }
      defer { close(descriptor) }
      guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return false }
      flock(descriptor, LOCK_UN)
      return true
    }

    @Test func itMakesItsFolderNamedByANewUUIDAndHoldsItsLock() throws {
      let temporary = try TemporaryRoots()
      let session = try LaunchSessionFolder(app: "com.example.drift", roots: temporary.roots)
      defer { session.remove() }
      #expect(UUID(uuidString: session.id) != nil)
      #expect(path(session.folder) == path(sessions(temporary).appending(path: session.id)))
      let lock = session.folder.appending(path: "session.lock")
      #expect(exists(lock))
      #expect(!isFree(lock))
    }

    @Test func eachLaunchHasASessionOfItsOwn() throws {
      let temporary = try TemporaryRoots()
      let first = try LaunchSessionFolder(app: "com.example.drift", roots: temporary.roots)
      defer { first.remove() }
      let second = try LaunchSessionFolder(app: "com.example.drift", roots: temporary.roots)
      defer { second.remove() }
      #expect(first.id != second.id)
      // The first's lock is held, so the second's sweep left it.
      #expect(exists(first.folder.appending(path: "session.lock")))
    }

    /// @see docs/wrappfile/stores.md § "Where each lives" - it's removed when the launch ends, however it ends
    @Test func removingItRemovesItsFolderAndStores() throws {
      let temporary = try TemporaryRoots()
      let session = try LaunchSessionFolder(app: "com.example.drift", roots: temporary.roots)
      let store = try StoreLocation(
        app: "com.example.drift", key: "scratch", retention: .session, sharedBy: .appBundleID,
        lock: nil, roots: temporary.roots, session: .launch(session.id))
      try store.make()
      #expect(exists(store.contents))
      session.remove()
      #expect(!exists(session.folder))
    }

    /// @see docs/wrappfile/stores.md § "Where each lives" - one a launch couldn't remove is removed by the app's next launch, which removes each session folder whose session.lock no one holds before it makes its own
    @Test func itSweepsSessionsWhoseLockIsFreeAndLeavesHeldOnes() throws {
      let temporary = try TemporaryRoots()
      let manager = FileManager.default
      let abandoned = sessions(temporary).appending(path: UUID().uuidString)
      let running = sessions(temporary).appending(path: UUID().uuidString)
      for folder in [abandoned, running] {
        try manager.createDirectory(
          at: folder.appending(path: "stores/scratch/contents"), withIntermediateDirectories: true)
        manager.createFile(
          atPath: folder.appending(path: "session.lock").path(percentEncoded: false),
          contents: nil)
      }
      // Another launch, still running, holds its session's lock in another process.
      let holder = try HeldLock(
        running.appending(path: "session.lock"), app: "com.example.drift")
      defer { holder.stop() }
      let session = try LaunchSessionFolder(app: "com.example.drift", roots: temporary.roots)
      defer { session.remove() }
      #expect(!exists(abandoned))
      #expect(exists(running.appending(path: "stores/scratch/contents")))
      #expect(exists(session.folder))
    }

    /// @see docs/app-runtime.md § "Before the first step" - it removes the folders of the app's earlier sessions whose lock is free
    @Test func itLeavesAnotherAppsSessions() throws {
      let temporary = try TemporaryRoots()
      let other = temporary.roots.temporary.appending(
        path: "com.example.other/sessions/\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
      FileManager.default.createFile(
        atPath: other.appending(path: "session.lock").path(percentEncoded: false), contents: nil)
      let session = try LaunchSessionFolder(app: "com.example.drift", roots: temporary.roots)
      defer { session.remove() }
      #expect(exists(other))
    }
  }
#endif
