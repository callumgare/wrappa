import CryptoKit
import Foundation
import Testing
import WrappaCoreModules
import WrappaExecutor
import WrappaRosetta
import WrappaTestSupport
import WrappaWine

@_spi(Testing) @testable import Wrappa

/// The Wine archive the real-Wine tests lay in, a local `wine-mac-builds` build, and
/// whether this Mac can run it.
private enum RealWine {
  static let archive = ProcessInfo.processInfo.environment["WRAPPA_TEST_WINE_ARCHIVE"]
    .map { URL(fileURLWithPath: $0) }

  /// Rosetta's runtime, which every Wine program needs on Apple silicon.
  static var rosetta: Bool {
    FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
  }

  static var available: Bool {
    guard let archive else { return false }
    return rosetta && FileManager.default.fileExists(atPath: archive.path(percentEncoded: false))
  }

  // swiftlint:disable tests_use_their_runs_folder
  /// The caches every test of the suite shares, so Wine is downloaded and unpacked once.
  static let caches = FileManager.default.temporaryDirectory.appending(
    path: "wrappa-real-wine-caches", directoryHint: .isDirectory)
  // swiftlint:enable tests_use_their_runs_folder
}

/// Builds with a real Wine, laid in by `WINE::INSTALL` from a local archive a test server
/// serves: only with `WRAPPA_TEST_WINE_ARCHIVE` naming one, on a Mac with Rosetta, and in
/// a Screen Slots login, never on the person's own screen. The null driver keeps every
/// program's windows off the screen.
/// @see docs/implementation-notes.md § "Testing core modules" - the real-Wine tests
@Suite(
  .serialized,
  .enabled(
    if: RealWine.available,
    "needs WRAPPA_TEST_WINE_ARCHIVE naming a local Wine archive, and Rosetta"))
struct RealWineTests {
  /// Builds a `.wap` file's app with the archive's Wine as the version `real-1.0`, its
  /// programs given the null driver unless asked not to (a check by hand's); the app, and
  /// the lines its steps wrote.
  func build(_ wapFile: String, id: String, nullDriver: Bool = true) async throws -> (
    app: URL, work: URL, lines: [String]
  ) {
    let archive = try #require(RealWine.archive)
    let work = try temporaryFolder("real-wine")
    let served = work.appending(path: "server", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: served, withIntermediateDirectories: true)
    let name = archive.lastPathComponent
    if (try? FileManager.default.linkItem(at: archive, to: served.appending(path: name))) == nil {
      try FileManager.default.copyItem(at: archive, to: served.appending(path: name))
    }
    let server = try await FixtureHTTPServer(serving: work)
    defer { server.stop() }
    let sha256 = try Self.sha256(of: archive)
    let versions: [[String: Any]] = [
      [
        "id": "real-1.0", "url": "\(server.origin)/\(name)", "sha256": sha256,
        "has": [
          "activation-policy", "app-embedded", "cocoa-start-wait", "color-depth",
          "gdi-scaled-centred", "host-event-time", "msync", "plugin-hook",
          "rosetta-fs-addr32", "rosetta-softice-probes", "view-layer",
        ],
      ]
    ]
    try FileManager.default.createDirectory(at: RealWine.caches, withIntermediateDirectories: true)
    var configuration = Configuration(
      caches: .isolated(at: RealWine.caches), resourceFolder: try builtProductsFolder())
    configuration.roots = try fixtureRoots(under: work.appending(path: "roots"))
    configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    configuration.coreModules = [Wine.self, Rosetta.self]
    configuration.coreModuleEnvironment = [
      "WRAPPA_TEST_WINE_VERSIONS": String(
        decoding: try JSONSerialization.data(withJSONObject: versions), as: UTF8.self),
      "WRAPPA_TEST_WINE_GRAPHICS": nullDriver ? "null" : "",
      "WRAPPA_TEST_WINE_IMAGES": "folder",
    ]
    let wrappa = try Wrappa(configuration: configuration).withHelloTimeLimit(testHelloTimeLimit)
    let file = work.appending(path: "app.wap")
    try wapFile.write(to: file, atomically: true, encoding: .utf8)
    var request = BuildRequest(file: file)
    request.app.id = id
    let app = work.appending(path: "Out/Built.app")
    request.destination = .init(app)
    let lines = Locked<[String]>([])
    try await wrappa.build(request) { event in
      guard event.kind == .output, case .string(let line)? = event.fields["line"] else { return }
      lines.update { $0.append(line) }
    }
    await wrappa.endHandlers()
    return (app, work, lines.get())
  }

  static func sha256(of file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hash = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
      hash.update(data: chunk)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// Wine processes still running from a folder: none should be, once a build is done.
  static func wineProcesses(under folder: URL) async throws -> [String] {
    let result = try await runProgram("/bin/ps", ["-axo", "pid=,command="])
    let path = folder.resolvingSymlinksInPath().path(percentEncoded: false)
    return result.output.split(separator: "\n").map(String.init).filter {
      $0.contains(path) && $0.contains("/wine")
    }
  }

  /// Every symbolic link in a folder that leads out of it, but a blocked letter's.
  static func linksOut(of folder: URL) -> [String] {
    // Standardized as each target is, which drops a leading /private.
    let root = (folder.resolvingSymlinksInPath().path(percentEncoded: false) as NSString)
      .standardizingPath
    let manager = FileManager.default
    var found: [String] = []
    let paths = manager.enumerator(atPath: root)?.allObjects.compactMap { $0 as? String } ?? []
    for path in paths {
      let full = (root as NSString).appendingPathComponent(path)
      guard let target = try? manager.destinationOfSymbolicLink(atPath: full),
        target != "blocked"
      else { continue }
      let resolved =
        target.hasPrefix("/")
        ? target
        : ((full as NSString).deletingLastPathComponent as NSString).appendingPathComponent(target)
      let standard = (resolved as NSString).standardizingPath
      if standard != root && !standard.hasPrefix(root + "/") {
        found.append("\(path) -> \(target)")
      }
    }
    return found
  }

  /// @see docs/modules/wine.md § "The prefix"
  /// @see docs/modules/wine.md § "The Windows user"
  /// @see docs/modules/wine.md § "Running programs"
  /// @see docs/modules/wine.md § "Sharing a Wine server"
  /// @see docs/modules/wine.md § "Per-session and per-Mac keys"
  @Test func aPrefixIsMadeProgramsRunAndItsPackedAtTheEnd() async throws {
    let (app, work, lines) = try await build(
      """
      USE wine
      APP --default-id=com.example.real-wine
      WINE::INSTALL --version=real-1.0
      WINE::PREFIX --create
      START wineserver --foreground --persistent AS wineserver
      RUN wine reg add 'HKCU\\Software\\WrappaTest' /v Beside /d server /f
      STOP wineserver
      RUN wine reg add 'HKCU\\Software\\WrappaTest' /v Alone /d shut-down /f
      RUN wine cmd /c echo wrappa-echo-read-back
      RUN grep -q '"Beside"="server"' SharedSupport/wine-prefix/user.reg
      RUN grep -q '"Alone"="shut-down"' SharedSupport/wine-prefix/user.reg
      LAUNCH /usr/bin/true
      """, id: "com.example.real-wine")
    defer { FixtureTree.remove(work) }
    let shared = app.appending(path: "Contents/SharedSupport")
    let manager = FileManager.default
    #expect(!manager.fileExists(atPath: shared.appending(path: "wine-prefix").path))
    #expect(manager.fileExists(atPath: shared.appending(path: "wine-prefix.json").path))
    let packed = shared.appending(path: "wine-prefix.dmg.folder")
    let user = try String(contentsOf: packed.appending(path: "user.reg"), encoding: .utf8)
    #expect(user.contains(#""EmulateModeset"="Y""#))
    #expect(
      (try? manager.destinationOfSymbolicLink(
        atPath: packed.appending(path: "dosdevices/z:").path)) == "blocked")
    #expect(manager.fileExists(atPath: packed.appending(path: "drive_c/windows/system32").path))
    // The profile is wrappa's, with none under the Mac user's name.
    let users = packed.appending(path: "drive_c/users")
    #expect(manager.fileExists(atPath: users.appending(path: "wrappa").path))
    #expect(!manager.fileExists(atPath: users.appending(path: NSUserName()).path))
    // No link wineboot made out of the prefix is left, z: included (blocked instead).
    #expect(Self.linksOut(of: packed).isEmpty, "\(Self.linksOut(of: packed))")
    // The host name's values are gone from the packed registry.
    let system = try String(contentsOf: packed.appending(path: "system.reg"), encoding: .utf8)
    #expect(!system.contains(#""Hostname"="#))
    #expect(!system.contains(#""NV Hostname"="#))
    let host = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? ""
    if host.count >= 6 { #expect(!system.lowercased().contains(host.lowercased())) }
    // A program's output is read back, as the step's.
    #expect(lines.contains { $0.contains("wrappa-echo-read-back") }, "\(lines.suffix(20))")
    #expect(try await Self.wineProcesses(under: work).isEmpty)
  }

  /// @see docs/modules/wine.md § "The prefix" - --delete removes the prefix
  @Test func anInstallerOnlyBuildDeletesThePrefix() async throws {
    let (app, work, _) = try await build(
      """
      USE wine
      APP --default-id=com.example.real-wine-delete
      WINE::INSTALL --version=real-1.0
      WINE::PREFIX --create
      RUN wine cmd /c ver
      WINE::PREFIX --delete
      LAUNCH /usr/bin/true
      """, id: "com.example.real-wine-delete")
    defer { FixtureTree.remove(work) }
    let shared = app.appending(path: "Contents/SharedSupport")
    #expect(!FileManager.default.fileExists(atPath: shared.appending(path: "wine-prefix").path))
    #expect(
      !FileManager.default.fileExists(atPath: shared.appending(path: "wine-prefix.json").path))
    #expect(try await Self.wineProcesses(under: work).isEmpty)
  }
}
