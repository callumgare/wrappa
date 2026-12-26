import Foundation
import Testing
import WrappaTestSupport

// The real-Wine test of Wine's session at launch (M6g), run with the rest of
// RealWineTests, in a Screen Slots login only.
extension RealWineTests {
  /// An app built with real Wine, opened headless twice: its program's write through a
  /// link is the store's, the shadow is kept for the next launch, which sees what the
  /// first wrote to the prefix, and each time the image is detached and no Wine is left.
  /// @see docs/modules/wine/prefix.md § "At launch"
  /// @see docs/modules/wine/prefix.md § "Shadows"
  /// @see docs/modules/wine/drives-and-links.md § "Links" - exactly, at launch
  @Test func anAppOpensWineInItsImageAndClosesItAtTheEnd() async throws {
    let (app, work, _) = try await build(
      """
      USE wine
      APP --default-id=com.example.real-wine-launch
      STORE saves --key=com.example.real-wine-launch.saves --retention=keep
      WINE::INSTALL --version=real-1.0
      WINE::PREFIX --create
      LAUNCH
        RUN
          wine cmd /c 'echo wrappa-saved> C:\\users\\wrappa\\Game\\save.txt'
        WITH
          MOUNT wine::link --source=store://saves/Game --target="C:\\users\\wrappa\\Game"
        END
        RUN wine cmd /c 'if not exist C:\\users\\wrappa\\kept.txt (echo kept> C:\\users\\wrappa\\kept.txt) else (echo seen> C:\\users\\wrappa\\seen.txt)'
      END
      """, id: "com.example.real-wine-launch")
    defer { FixtureTree.remove(work) }
    let home = work.appending(path: "home", directoryHint: .isDirectory)
    let copy = try Self.withDebugLauncher(app, in: work)
    let id = "com.example.real-wine-launch"
    let place = home.appending(path: "Library/Caches/wrappa/wine/\(id)")
    let stores = home.appending(path: "Library/Application Support/\(id)/stores")
    for launch in 1...2 {
      let result = try await Self.openHeadless(copy, home: home, work: work)
      #expect(result.status == 0, "launch \(launch): \(result.errorOutput)")
      #expect(
        !FileManager.default.fileExists(
          atPath: place.appending(path: ".prefix.folder-imaging.json").path),
        "launch \(launch) left the image attached")
      #expect(try await Self.wineProcesses(under: work).isEmpty)
    }
    let saved = try String(
      contentsOf: stores.appending(path: "\(id).saves/contents/Game/save.txt"), encoding: .utf8)
    #expect(saved.contains("wrappa-saved"))
    // The shadow: what the first launch wrote outside any link is there for the second.
    let shadows = stores.appending(path: "cafe.cals.wrappa.wine.prefix-data/contents/shadow")
    let shadow = try #require(
      try FileManager.default.contentsOfDirectory(atPath: shadows.path).first)
    let profile = shadows.appending(path: "\(shadow)/drive_c/users/wrappa")
    #expect(FileManager.default.fileExists(atPath: profile.appending(path: "kept.txt").path))
    #expect(FileManager.default.fileExists(atPath: profile.appending(path: "seen.txt").path))
    #expect(!FileManager.default.fileExists(atPath: profile.appending(path: "Game/save.txt").path))
  }

  /// A copy of the app given the debug-built launcher, as the `launch/` cases run it
  /// (docs/testing.md § "Running the launcher headless").
  static func withDebugLauncher(_ app: URL, in work: URL) throws -> URL {
    let copy = work.appending(path: "run/Built.app", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: app, to: copy)
    let launcher = copy.appending(path: "Contents/MacOS/wrappa-launcher")
    try FileManager.default.removeItem(at: launcher)
    try placeExecutable(
      try builtProductsFolder().appending(path: "wrappa-launcher"), at: launcher)
    return copy
  }

  /// Opens the app headless with a home of the test's, its Wine given the null driver and
  /// folder images.
  static func openHeadless(_ app: URL, home: URL, work: URL) async throws -> ProgramResult {
    let temporary = work.appending(path: "run-tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    return try await runProgram(
      app.appending(path: "Contents/MacOS/wrappa-launcher").path(percentEncoded: false),
      ["--headless"],
      environment: [
        "HOME": home.path(percentEncoded: false), "TMPDIR": temporary.path(percentEncoded: false),
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "WRAPPA_TEST_WINE_GRAPHICS": "null",
        "WRAPPA_TEST_WINE_IMAGES": "folder", "WRAPPA_TEST_HELLO_LIMIT": testHelloTimeLimitSeconds,
        "WRAPPA_TEST_SHARED_DOWNLOADS": work.appending(path: "shared-downloads")
          .path(percentEncoded: false),
      ])
  }
}
