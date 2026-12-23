import Darwin
import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// An app whose Wine session is opened at launch with `FolderImaging`: its packed image
/// and record, its `prefix-data` and `temp` stores, its launch place, and a registry
/// layer's file; packing again is a rebuild, a new image with a new hash.
final class LaunchedApp: @unchecked Sendable {
  let root: TemporaryFolder
  let contents: URL
  let prefixData: URL
  var temp: URL
  let place: WineLaunchPlace
  let layerFile: URL
  let imaging = FolderImaging()
  private let lock = NSLock()
  private var lines: [String] = []

  init() throws {
    root = try TemporaryFolder("launch-session")
    contents = try root.folder("Drift.app/Contents")
    prefixData = try root.folder("stores/prefix-data")
    temp = try root.folder("stores/temp")
    place = WineLaunchPlace(appID: "com.example.drift", caches: try root.folder("caches"))
    layerFile = root.url.appending(path: "stores/layers/drift.reg")
    try write(
      "REGEDIT4\n\n[HKEY_CURRENT_USER\\Software\\Drift]\n\"Volume\"=dword:00000002\n",
      to: layerFile)
    try pack()
  }

  /// Packs the prefix the build makes into the app's image: `C:\Iji\iji.ini` the build's
  /// default, and no `Software\Drift` in `user.reg`.
  func pack() throws {
    let source = try root.folder("source-\(UUID().uuidString)")
    try write("build default\n", to: source.appending(path: "drive_c/Iji/iji.ini"))
    try FileManager.default.createDirectory(
      at: source.appending(path: "dosdevices"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: source.appending(path: "dosdevices/c:").path, withDestinationPath: "../drive_c")
    try write(
      "WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n"
        + "[Software\\\\Other] 1700000000\n\"On\"=dword:00000001\n\n",
      to: source.appending(path: "user.reg"))
    try write(
      "WINE REGISTRY Version 2\n;; All keys relative to \\\\Machine\n\n",
      to: source.appending(path: "system.reg"))
    let sharedSupport = contents.appending(path: "SharedSupport", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: sharedSupport, withIntermediateDirectories: true)
    let image = sharedSupport.appending(path: PrefixImage.imageName)
    try imaging.makeImage(of: source, at: image)
    let record = try PrefixRecord(
      version: WineVersion(id: "fake-1.0-build1", has: []), image: image)
    try record.data.write(to: sharedSupport.appending(path: PrefixRecord.fileName))
  }

  func session() throws -> WineLaunchSession {
    try WineLaunchSession(
      contents: contents, place: place, prefixData: prefixData, temp: temp, imaging: imaging)
  }

  var log: @Sendable (String) -> Void {
    { [self] line in lock.withLock { lines.append(line) } }
  }

  var logged: [String] { lock.withLock { lines } }

  func server(_ session: WineLaunchSession) -> WineServer {
    WineServer(
      installation: session.installation, runner: PlainWineProgramRunner(), environment: [:])
  }

  /// A session opened.
  func open() async throws -> WineLaunchSession {
    let session = try session()
    try await session.open(server: server(session), log: log)
    return session
  }

  /// `C:\Iji\*.ini` linked into a store.
  func linkIni(_ session: WineLaunchSession) throws -> URL {
    let store = root.url.appending(path: "stores/saves", directoryHint: .isDirectory)
    try session.place(
      WineLink(
        source: store, windowsTarget: #"C:\Iji\*.ini"#, prefix: session.place.prefix,
        setAside: session.setAside(named: "iji")))
    return store
  }

  /// The registry layer composed.
  func composeLayer(_ session: WineLaunchSession) throws {
    try session.recompose(log: log) {
      $0.append(RegistryLayer(file: layerFile, owns: [.key(#"HKCU\Software\Drift"#)]))
    }
  }

  /// Wine saving a new `Volume` into the attached image's `user.reg`.
  func wineSaves(volume: UInt32, in session: WineLaunchSession) throws {
    var registry = try PrefixRegistry(prefix: session.place.prefix)
    try registry.set(#"HKCU\Software\Drift"#, "Volume", .dword(volume))
    try registry.write(to: session.place.prefix)
  }

  /// The Mac restarted after the kill: the image detached, its shadow kept.
  func macRestarted() {
    _ = imaging.detach(place.prefix)
  }

  var layerText: String { text(at: layerFile) ?? "" }
}

/// A killed session's leftovers are recovered against its own image and shadow, never
/// the image attached for the next launch.
/// @see docs/internals/wine.md § "Recovering a killed session"
@Suite struct LaunchSessionRecoveryTests {
  @Test func aKilledSessionsLayerIsSplitOnItsOwnImageAfterARebuild() async throws {
    let app = try LaunchedApp()
    let killed = try await app.open()
    try app.composeLayer(killed)
    try app.wineSaves(volume: 3, in: killed)
    // Killed with its image attached; then the app is rebuilt.
    try app.pack()
    let next = try await app.open()
    #expect(!app.layerText.contains("[-"), "\(app.layerText)")
    #expect(app.layerText.contains(#""Volume"=dword:00000003"#), "\(app.layerText)")
    #expect(try next.state.read().attached?.shadow == next.shadow.path(percentEncoded: false))
    try await next.close(server: app.server(next), log: app.log)
  }

  @Test func aStoresCopyIsntOverwrittenByARebuildsDefault() async throws {
    let app = try LaunchedApp()
    let killed = try await app.open()
    let store = try app.linkIni(killed)
    try write("the person's save\n", to: store.appending(path: "iji.ini"))
    app.macRestarted()
    try app.pack()
    let next = try await app.open()
    #expect(text(at: store.appending(path: "iji.ini")) == "the person's save\n")
    #expect(app.logged.contains { $0.contains("replaced by another") && $0.contains("dropped") })
    #expect(try next.state.read().links.count == 2)
    try await next.close(server: app.server(next), log: app.log)
  }

  @Test func aKilledSessionOnTheSameImageIsRecoveredAsEver() async throws {
    let app = try LaunchedApp()
    let killed = try await app.open()
    let store = try app.linkIni(killed)
    try app.composeLayer(killed)
    try write("made\n", to: killed.place.prefix.appending(path: "drive_c/Iji/new.ini"))
    try app.wineSaves(volume: 4, in: killed)
    app.macRestarted()
    let next = try await app.open()
    #expect(text(at: store.appending(path: "new.ini")) == "made\n")
    #expect(app.layerText.contains(#""Volume"=dword:00000004"#), "\(app.layerText)")
    #expect(app.logged.contains { $0.contains("new.ini") })
    #expect(!app.logged.contains { $0.contains("dropped") })
    #expect(text(at: next.place.prefix.appending(path: "drive_c/Iji/iji.ini")) == "build default\n")
    try await next.close(server: app.server(next), log: app.log)
  }

  @Test func aKilledSessionWhoseShadowIsGoneIsDroppedUnsplit() async throws {
    let app = try LaunchedApp()
    let killed = try await app.open()
    try app.composeLayer(killed)
    try app.wineSaves(volume: 5, in: killed)
    app.macRestarted()
    try FileManager.default.removeItem(at: killed.shadow)
    let before = app.layerText
    let next = try await app.open()
    #expect(app.layerText == before)
    #expect(app.logged.contains { $0.contains("shadow") && $0.contains("dropped") })
    try await next.close(server: app.server(next), log: app.log)
  }

  /// @see docs/internals/wine.md § "Recovering a killed session" - a link or drive whose recovery keeps failing is dropped
  @Test func aLinkWhoseRecoveryKeepsFailingIsDroppedLeavingItsFiles() async throws {
    let app = try LaunchedApp()
    let killed = try await app.open()
    let store = try app.linkIni(killed)
    try write("made\n", to: killed.place.prefix.appending(path: "drive_c/Iji/new.ini"))
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.path)
    }
    let next = try await app.open()
    #expect(app.logged.contains { $0.contains("failed twice") && $0.contains("Iji") })
    #expect(try next.state.read().links.count == 2)
    #expect(text(at: next.place.prefix.appending(path: "drive_c/Iji/new.ini")) == "made\n")
    try await next.close(server: app.server(next), log: app.log)
  }

  /// @see docs/modules/wine/prefix.md § "At launch" - an open that fails partway closes what it opened
  @Test func anOpenThatFailsPartwayDetachesTheImage() async throws {
    let app = try LaunchedApp()
    try FileManager.default.removeItem(at: app.temp)
    try write("not a folder", to: app.temp)
    await #expect(throws: (any Error).self) { _ = try await app.open() }
    #expect(!app.imaging.isAttached(at: app.place.prefix))
    #expect(linkTarget(at: app.place.appLink) == nil)
    #expect(try app.session().state.read().isEmpty)
  }

  /// @see docs/modules/wine/drives-and-links.md § "Drives" - a launch's drive at a letter the session holds is refused
  @Test func aSecondDriveAtALetterTheSessionHoldsIsRefused() async throws {
    let app = try LaunchedApp()
    let session = try await app.open()
    try session.place(WineDrive(letter: "e", link: "/Volumes/One"))
    #expect(throws: WineError.self) {
      try session.place(WineDrive(letter: "e", link: "/Volumes/Two"))
    }
    #expect(linkTarget(at: session.place.prefix.appending(path: "dosdevices/e:")) == "/Volumes/One")
    try await session.close(server: app.server(session), log: app.log)
  }
}
