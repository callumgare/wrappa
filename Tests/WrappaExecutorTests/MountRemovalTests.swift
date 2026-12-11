import Foundation
import Synchronization
import Testing
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaRuntime

@testable import WrappaExecutor

/// Removing a mount never follows a link a step made out of the tree.
/// @see docs/isolation.md § "The Mac's own system files" - a build never writes outside the app
@Suite struct MountRemovalTests {
  /// A `MOUNT` at `dir/m`, then a step replaces `dir` with a link to a folder outside the
  /// app holding its own `m`: the stage's end leaves that `m` alone, and warns.
  @Test func aLinkMadeAboveAMountIsntFollowedWhenItsRemoved() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-mount-removal-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? AppTree.removeTree(root) }
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    let temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
    let source = root.appending(path: "source.txt")
    // Stands in for ~/Documents: a folder outside the app with a file named as the mount.
    let outside = root.appending(path: "outside", directoryHint: .isDirectory)
    for folder in [contents, temporary, outside] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try Data("source\n".utf8).write(to: source)
    try Data("theirs\n".utf8).write(to: outside.appending(path: "m"))
    try FileManager.default.createDirectory(
      at: outside.appending(path: "made"), withIntermediateDirectories: true)

    let warnings = Mutex<[String]>([])
    let roots = Roots(
      home: root.appending(path: "home"), sharedDownloads: root.appending(path: "shared"),
      temporary: temporary)
    let mounts = BuildMounts(
      roots: roots, appID: "com.example.mounts", session: "s", lockWait: nil, lockStores: [:],
      onWaiting: { _, _, _ in }, onTaken: { _, _ in },
      onWarning: { message in warnings.withLock { $0.append(message) } })
    let context = BuildStepContext(
      contents: contents, access: Access(paths: [root.path(percentEncoded: false)]),
      temporary: temporary, place: StepPlace(number: 1, stage: 0, asName: "kept"),
      mounts: mounts
    ) { _, _ in }
    let spec = try MountSpec.parse(
      .string("type=bind,source=\(source.path(percentEncoded: false)),target=dir/made/m"))
    try await context.keepMount(spec)
    #expect(FileManager.default.fileExists(atPath: contents.appending(path: "dir/made/m").path))

    // What a later step does: `rm -rf dir && ln -s <outside> dir`.
    try FileManager.default.removeItem(at: contents.appending(path: "dir"))
    try FileManager.default.createSymbolicLink(
      at: contents.appending(path: "dir"), withDestinationURL: outside)
    try Data("theirs\n".utf8).write(to: outside.appending(path: "made/m"))

    await endAlive(stage: 0, processes: ProcessTable(), mounts: mounts)
    #expect(FileManager.default.fileExists(atPath: outside.appending(path: "made/m").path))
    #expect(FileManager.default.fileExists(atPath: outside.appending(path: "made").path))
    #expect(FileManager.default.fileExists(atPath: outside.appending(path: "m").path))
    #expect(warnings.withLock { $0.count } == 1)
  }

  /// With nothing changed, the mount and the folders made for it go at the stage's end.
  @Test func aMountAndTheFoldersMadeForItAreRemoved() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-mount-removal-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? AppTree.removeTree(root) }
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    let temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
    let source = root.appending(path: "source.txt")
    for folder in [contents, temporary] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try Data("source\n".utf8).write(to: source)
    let roots = Roots(
      home: root.appending(path: "home"), sharedDownloads: root.appending(path: "shared"),
      temporary: temporary)
    let mounts = BuildMounts(
      roots: roots, appID: "com.example.mounts", session: "s", lockWait: nil, lockStores: [:],
      onWaiting: { _, _, _ in }, onTaken: { _, _ in })
    let context = BuildStepContext(
      contents: contents, access: Access(paths: [root.path(percentEncoded: false)]),
      temporary: temporary, place: StepPlace(number: 1, stage: 0, asName: "kept"),
      mounts: mounts
    ) { _, _ in }
    try await context.keepMount(
      try MountSpec.parse(
        .string("type=bind,source=\(source.path(percentEncoded: false)),target=dir/made/m")))
    await endAlive(stage: 0, processes: ProcessTable(), mounts: mounts)
    #expect(!FileManager.default.fileExists(atPath: contents.appending(path: "dir").path))
  }
}

/// @see docs/wrappfile/processes-and-mounts.md § "What ends them" - a store a mount links to stays locked while a process started beside the mount is alive
@Suite struct MountedStoreLockTests {
  @Test(.timeLimit(.minutes(1))) func anUnmountedStoresLockIsHeldUntilAProcessThatReachesItEnds()
    async throws
  {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-mount-lock-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? AppTree.removeTree(root) }
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    let temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
    for folder in [contents, temporary] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let roots = Roots(
      home: root.appending(path: "home"), sharedDownloads: root.appending(path: "shared"),
      temporary: temporary)
    let lock = StoreLockKey(key: "com.example.mounts.cache", sharedBy: .appBundleID)
    let store = BuildStore(
      key: "com.example.mounts.cache", retention: .cache, sharedBy: .appBundleID, lock: lock)
    let location = try StoreLocation(
      app: "com.example.mounts", key: store.key, retention: .cache, sharedBy: .appBundleID,
      lock: lock, roots: roots, session: nil)
    let mounts = BuildMounts(
      roots: roots, appID: "com.example.mounts", session: "s", lockWait: nil, lockStores: [:],
      onWaiting: { _, _, _ in }, onTaken: { _, _ in })
    let session = BuildSession(
      folder: root.appending(path: "session", directoryHint: .isDirectory),
      searchPath: ProgramResolver.macOSFolders, onProcessOutput: { _, _, _ in })
    func context(_ number: Int, _ name: String) -> BuildStepContext {
      BuildStepContext(
        contents: contents, access: Access(), temporary: temporary, session: session,
        place: StepPlace(number: number, stage: 0, asName: name), mounts: mounts,
        stores: ["cache": store]
      ) { _, _ in }
    }
    try await context(1, "cache").keepMount(
      try MountSpec.parse(.string("type=store,source=cache,target=cache/")))
    #expect(StoreLock.state(of: location)?.held == true)
    try await context(2, "server").startProcess(
      "/bin/sleep", arguments: ["30"], environment: ["PATH": "/usr/bin:/bin"])
    try await context(3, "cache").unmount("cache")
    #expect(!FileManager.default.fileExists(atPath: contents.appending(path: "cache").path))
    #expect(StoreLock.state(of: location)?.held == true)
    try await context(4, "server").stopProcess("server")
    // A flock can outlast its file's close for a few milliseconds while another thread
    // starts a process, so it's given a moment.
    var held = StoreLock.state(of: location)?.held
    for _ in 0..<200 where held == true {
      try await Task.sleep(for: .milliseconds(5))
      held = StoreLock.state(of: location)?.held
    }
    #expect(held == false)
  }
}
