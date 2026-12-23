import Darwin
import Foundation
import Synchronization
import Testing
import WrappaTestSupport

@_spi(Testing) @testable import WineKit

/// What a caller's own launcher does through `WineKit` alone, beyond what the module's
/// launch half uses (Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher").
@Suite struct CallerLauncherTests {
  /// @see docs/modules/wine/running-programs.md § "Running programs" - the launch options, exactly
  @Test func theRunnersLaunchOptionsAreReadAsValues() throws {
    let options = try WineLaunchOptions(options: [
      "graphics": "direct-3d", "window": "fullscreen", "mouse": "grab-early",
      "quit-key": "alt+f4", "clean-exit-log": #"C:\Game\game.log"#,
      "clean-exit-line": "bye", "clear": #"C:\Game\a.tmp;C:\Game\b"#,
    ])
    #expect(options.graphics == .direct3D)
    #expect(options.window == .fullscreen)
    #expect(options.mouse == .grabEarly)
    #expect(options.cleanExit == .init(log: #"C:\Game\game.log"#, line: "bye"))
    #expect(options.clear == [#"C:\Game\a.tmp"#, #"C:\Game\b"#])
    #expect(options.inert == ["window", "mouse", "quit-key"])
    #expect(try WineLaunchOptions.DisplayMode(parsing: "640x480x16").text == "640x480x16")
  }

  /// @see docs/modules/wine/running-programs.md § "Running programs" - the launch options, exactly
  @Test(arguments: [
    ["graphics": "opengl"], ["clean-exit-log": #"C:\x.log"#], ["quit-confirm-key": "y"],
    ["clear": #"C:\"#], ["clear": #"D:\x"#], ["clear": #"C:\a\..\b"#],
    ["display-mode": "100x100"], ["display-mode": "640x480x24"], ["fullscreen": "yes"],
  ])
  func whatTheRunnerRefusesIsRefused(_ given: [String: String]) {
    #expect(throws: WineError.self) { try WineLaunchOptions(options: given) }
  }

  /// @see docs/modules/wine/prefix.md § "Packing" - A record of another format, or none, is refused when the prefix is opened, naming both formats
  @Test func aRecordOfAFormatWithNoMigrationIsRefusedNamingBoth() throws {
    let folder = try TemporaryFolder()
    let file = folder.url.appending(path: PrefixRecord.fileName)
    for format in [0, 2] {
      try write(Self.recordText(format: format), to: file)
      let error = #expect(throws: WineError.self) { try PrefixRecord.read(from: file) }
      #expect(
        error?.message
          == "wine-prefix.json is format \(format), and this WineKit reads format 1")
    }
  }

  /// Format 1 has no older format, so the mechanism is tested with a step of the test's
  /// own, from a made-up format 0.
  /// @see docs/modules/wine/prefix.md § "Packing" - unless the library can migrate it
  @Test func aRecordOfAnOlderFormatIsMigratedAsItsRead() throws {
    #expect(PrefixRecord.migrations.isEmpty)
    let folder = try TemporaryFolder()
    let file = folder.url.appending(path: PrefixRecord.fileName)
    try write(Self.recordText(format: 0, version: "old-name"), to: file)
    let record = try PrefixRecord.read(from: file, migrations: [Self.renaming])
    #expect(record.format == 1)
    #expect(record.migratedFrom == 0)
    #expect(record.wine.version == "fake-1.0-build1")
    #expect(!String(decoding: record.data, as: UTF8.self).contains("migrated"))
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - migrating a prefix of an older format
  @Test func aPrefixOfAnOlderFormatIsMigratedOnceInItsShadow() async throws {
    let app = try LaunchedApp()
    let file = app.contents.appending(path: "SharedSupport/\(PrefixRecord.fileName)")
    let packed = try PrefixRecord.read(from: file)
    try write(
      Self.recordText(format: 0, version: "old-name", sha256: packed.image.sha256), to: file)
    let session = try WineLaunchSession(
      contents: app.contents, place: app.place, prefixData: app.prefixData, temp: app.temp,
      imaging: app.imaging, migrations: [Self.renaming])
    #expect(session.record.migratedFrom == 0)
    try await session.open(server: app.server(session), log: app.log)
    let stamp = session.place.prefix.appending(path: "migrated.txt")
    #expect(try String(contentsOf: stamp, encoding: .utf8) == "1")
    #expect(app.logged.contains { $0.contains("format 0") })
    try await session.close(server: app.server(session), log: app.log)
    try await session.open(server: app.server(session), log: app.log)
    #expect(try String(contentsOf: stamp, encoding: .utf8) == "1")
    try await session.close(server: app.server(session), log: app.log)
  }

  /// Two steps, the second failing: the marker says the first was done, so the next try
  /// goes on from the second, never running the first again.
  /// @see docs/internals/wine.md § "Migrating a prefix" - the marker is written after each step
  @Test func aMigrationThatFailsPartwayGoesOnFromTheStepAfterTheLastDone() throws {
    let folder = try TemporaryFolder()
    let prefix = folder.url
    let failing = Mutex(true)
    let steps = [
      PrefixMigration(from: 1, record: { _ in }, prefix: { try Self.count("first", in: $0) }),
      PrefixMigration(
        from: 2, record: { _ in },
        prefix: { prefix in
          if failing.withLock({ $0 }) { throw WineError("the second step failed") }
          try Self.count("second", in: prefix)
        }),
    ]
    #expect(throws: WineError.self) {
      try PrefixMigration.migrate(prefix: prefix, from: 1, migrations: steps, to: 3)
    }
    let marker = prefix.appending(path: PrefixMigration.markerName)
    #expect(try String(contentsOf: marker, encoding: .utf8) == "2\n")
    failing.withLock { $0 = false }
    #expect(try PrefixMigration.migrate(prefix: prefix, from: 1, migrations: steps, to: 3))
    #expect(try String(contentsOf: marker, encoding: .utf8) == "3\n")
    #expect(try Self.counted("first", in: prefix) == 1)
    #expect(try Self.counted("second", in: prefix) == 1)
    #expect(try !PrefixMigration.migrate(prefix: prefix, from: 1, migrations: steps, to: 3))
  }

  static func count(_ name: String, in prefix: URL) throws {
    let file = prefix.appending(path: "\(name).txt")
    try Data("\(((try? counted(name, in: prefix)) ?? 0) + 1)".utf8).write(to: file)
  }

  static func counted(_ name: String, in prefix: URL) throws -> Int {
    Int(try String(contentsOf: prefix.appending(path: "\(name).txt"), encoding: .utf8)) ?? 0
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - Windows processes found by their exe's name
  @Test func aWindowsProcessIsFoundByItsExesName() throws {
    let wine = try FakeWine()
    let pid = try wine.startProgram(#"C:\Games\Drift\GAME.exe"#)
    try wine.startProgram("other.exe")
    let found = WineProcesses(wine.installation).named("game.EXE")
    #expect(found.map(\.pid) == [pid])
    #expect(WineProcesses(wine.installation).named("missing.exe").isEmpty)
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - a program's output, streamed as it runs
  @Test func aProgramsOutputIsStreamedAsItRuns() async throws {
    let folder = try TemporaryFolder()
    let output = folder.url.appending(path: "out.log")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let go = folder.url.appending(path: "go")
    let program = try PlainWineProgramRunner().start(
      WineProgramLaunch(
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: [
          "-c",
          #"echo first; while [ ! -e "$0" ]; do sleep 0.02; done; echo second >&2; printf last"#,
          go.path,
        ], environment: [:], output: output))
    let run = WineRun(
      program: program, output: output, started: Date(), cleanExit: nil,
      prefix: folder.url)
    var lines = run.output.makeAsyncIterator()
    // The first line comes while the program still waits.
    #expect(await lines.next() == "first")
    #expect(program.exitStatus == nil)
    try Data().write(to: go)
    #expect(await lines.next() == "second")
    #expect(await lines.next() == "last")
    #expect(await lines.next() == nil)
    #expect(await run.wait() == 0)
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - accessories
  @Test func programsKeptAsAccessoriesHaveItInTheRegistry() async throws {
    let app = try LaunchedApp()
    try Self.giveRecord(app, has: [.activationPolicy])
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    try session.keepAsAccessories(["bfgclient.exe", "bfgprocess.exe"])
    let registry = try PrefixRegistry(prefix: session.place.prefix)
    for name in ["bfgclient.exe", "bfgprocess.exe"] {
      #expect(
        registry.value(
          #"HKCU\Software\Wine\AppDefaults\"# + name + #"\Mac Driver"#,
          "ActivationPolicy") == .string("accessory"))
    }
    try await session.close(server: app.server(session), log: app.log)
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - accessories
  @Test func accessoriesAreRefusedWithoutActivationPolicy() async throws {
    let app = try LaunchedApp()
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    #expect(throws: WineError.self) { try session.keepAsAccessories(["bfgclient.exe"]) }
    try await session.close(server: app.server(session), log: app.log)
  }

  /// Links and layers given in code: a store linked at a Windows path, what a program
  /// writes there collected, and a registry layer composed then split.
  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - links and registry layers given in code
  @Test func linksAndLayersAreGivenInCode() async throws {
    let app = try LaunchedApp()
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    let saves = try app.root.folder("stores/saves")
    try session.placeLink(from: saves, to: #"C:\Iji\*.ini"#, fromStore: true)
    #expect(
      try String(contentsOf: saves.appending(path: "iji.ini"), encoding: .utf8) == "build default\n"
    )
    let layer = RegistryLayer(file: app.layerFile, owns: [.key(#"HKCU\Software\Drift"#)])
    try session.addLayer(layer)
    var registry = try PrefixRegistry(prefix: session.place.prefix)
    #expect(registry.value(#"HKCU\Software\Drift"#, "Volume") == .dword(2))
    try registry.set(#"HKCU\Software\Drift"#, "Volume", .dword(5))
    try registry.write(to: session.place.prefix)
    try session.removeLayer(file: app.layerFile)
    #expect(try String(contentsOf: app.layerFile, encoding: .utf8).contains("00000005"))
    try session.removeLink(at: #"C:\Iji\*.ini"#)
    try await session.close(server: app.server(session), log: app.log)
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - a link from a store's folder inside the app is refused
  @Test func aLinkFromAStoreInsideTheAppIsRefused() async throws {
    let app = try LaunchedApp()
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    let inApp = app.contents.appending(path: "SharedSupport", directoryHint: .isDirectory)
    let error = #expect(throws: WineError.self) {
      try session.placeLink(from: inApp, to: #"C:\Iji\*.ini"#, fromStore: true)
    }
    #expect(error?.message.contains("fromStore: false") == true)
    try session.placeLink(from: inApp, to: #"C:\Iji\*.ini"#, fromStore: false)
    try session.removeLink(at: #"C:\Iji\*.ini"#)
    try await session.close(server: app.server(session), log: app.log)
  }

  /// @see docs/modules/wine/drives-and-links.md § "Drives" - exactly, at launch
  @Test func aLaunchDriveIsACall() async throws {
    #expect(throws: WineError.self) { try WineLaunchDrive(letter: "c", folder: .mac("/tmp")) }
    #expect(throws: WineError.self) {
      try WineLaunchDrive(letter: "d", folder: .mac("/tmp"), label: "DISC")
    }
    let app = try LaunchedApp()
    let session = try app.session()
    try await session.open(server: app.server(session), log: app.log)
    let saves = try app.root.folder("stores/drive-a")
    let drive = try WineLaunchDrive(
      letter: "A", folder: .store(saves), label: "SAVES", seed: .image("Iji"))
    try drive.place(in: session)
    #expect(FileManager.default.fileExists(atPath: saves.appending(path: "iji.ini").path))
    #expect(
      try String(contentsOf: saves.appending(path: ".windows-label"), encoding: .utf8) == "SAVES")
    let link = session.place.prefix.appending(path: "dosdevices/a:")
    #expect(
      realPath(link) == realPath(saves))
    try drive.remove(from: session)
    try await session.close(server: app.server(session), log: app.log)
  }

  /// The library refuses each folder `WINE::DRIVE` in a `LAUNCH` refuses, so a caller's
  /// own launcher can't place one the module wouldn't.
  /// @see docs/modules/wine/drives-and-links.md § "Drives" - exactly, at launch
  @Test(arguments: [
    WineLaunchDrive.Folder.app("../Elsewhere"), .app("SharedSupport/../../x"), .app(""),
    .app("./"), .app("/SharedSupport"), .mac("Volumes/Drift"), .image(#"..\x"#),
    .image(#"C:\Game\..\..\x"#), .image(#"D:\Game"#), .image("wine://E:/Game"),
  ])
  func aLaunchDrivesFolderIsRefusedAsTheModuleRefusesIt(_ folder: WineLaunchDrive.Folder) {
    #expect(throws: WineError.self) { try WineLaunchDrive(letter: "d", folder: folder) }
    let store = URL(fileURLWithPath: "/tmp/store", isDirectory: true)
    if case .mac = folder { return }
    #expect(throws: WineError.self) {
      try WineLaunchDrive(letter: "d", folder: .store(store), seed: folder)
    }
  }

  /// @see docs/modules/wine/drives-and-links.md § "Drives" - exactly, at launch
  @Test func aLaunchDrivesFolderInTheAppOrImageMayClimbWithinIt() throws {
    for folder: WineLaunchDrive.Folder in [
      .app("SharedSupport/../SharedSupport/discs/"), .image(#"C:\Game\..\Discs"#),
      .image(#"Game/Discs"#), .mac("/Volumes/Drift"),
    ] {
      _ = try WineLaunchDrive(letter: "d", folder: folder)
    }
    #expect(
      try WineLaunchDrive.resolved(.app("./SharedSupport/../SharedSupport/discs/"), as: "")
        == .app("SharedSupport/discs"))
    #expect(try WineLaunchDrive.resolved(.image(#"C:\Game\..\Discs"#), as: "") == .image("Discs"))
  }

  // MARK: Helpers

  /// A migration from a made-up format 0, whose record named the version
  /// `old-name`, and whose prefix lacks `migrated.txt`.
  static let renaming = PrefixMigration(
    from: 0,
    record: { record in
      var wine = record["wine"] as? [String: Any] ?? [:]
      if wine["version"] as? String == "old-name" { wine["version"] = "fake-1.0-build1" }
      record["wine"] = wine
    },
    prefix: { prefix in
      let stamp = prefix.appending(path: "migrated.txt")
      let count = (try? String(contentsOf: stamp, encoding: .utf8)).flatMap { Int($0) } ?? 0
      try Data("\(count + 1)".utf8).write(to: stamp)
    })

  static func recordText(
    format: Int, version: String = "fake-1.0-build1", sha256: String = "feed"
  ) -> String {
    #"{"format": \#(format), "wine": {"version": "\#(version)", "has": []}, "#
      + #""image": {"sha256": "\#(sha256)"}, "drives": []}"#
  }

  /// The app's record rewritten with these features.
  static func giveRecord(_ app: LaunchedApp, has features: Set<WineFeature>) throws {
    let file = app.contents.appending(path: "SharedSupport/\(PrefixRecord.fileName)")
    var record = try PrefixRecord.read(from: file)
    record.wine = PrefixRecord.Wine(
      version: record.wine.version, has: features.map(\.rawValue))
    try record.write(to: file)
  }
}
