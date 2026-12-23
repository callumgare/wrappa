import Foundation
import Testing

/// The wine module's tools, through the CLI, for an app never opened: its home folder a
/// temporary one, so no test reads the real `~/Library`.
/// @see docs/modules/wine/prefix.md § "Tools"
@Suite struct WineToolCommandTests {
  /// An app with a bundle id and no prefix record, and a home folder of its own.
  struct App {
    let folder: URL
    var app: URL { folder.appending(path: "Drift.app", directoryHint: .isDirectory) }
    var home: URL { folder.appending(path: "home", directoryHint: .isDirectory) }

    init() throws {
      folder = FileManager.default.temporaryDirectory
        .appending(path: "wrappa-wine-tools-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(
        at: app.appending(path: "Contents"), withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
      let plist = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": "com.example.wine-tools-\(UUID().uuidString)"],
        format: .xml, options: 0)
      try plist.write(to: app.appending(path: "Contents/Info.plist"))
    }

    func run(_ arguments: String...) async throws -> Ran {
      try await runWrappa(
        ["module", "wine"] + arguments, in: folder,
        environment: ["HOME": home.path(percentEncoded: false)])
    }

    func remove() { removeFolder(folder) }
  }

  /// @see docs/modules/wine/prefix.md § "Tools" - An app with no record, or whose store has never been made, has no shadows
  @Test func anAppNeverOpenedHasNoShadows() async throws {
    let app = try App()
    defer { app.remove() }
    let ran = try await app.run("shadows", "Drift.app", "--format", "json")
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let value = try JSONSerialization.jsonObject(with: Data(ran.output.utf8))
    #expect((value as? [Any])?.isEmpty == true, "\(ran.output)")
  }

  @Test func auditingAnAppNeverOpenedFails() async throws {
    let app = try App()
    defer { app.remove() }
    let ran = try await app.run("audit", "Drift.app")
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("hasn't been opened"), "\(ran.errorOutput)")
  }
}
