import Foundation
import RosettaKit
import Testing
import WrappaRosetta
import WrappaTestSupport

@testable import Wrappa

/// The rosetta module's helper, as checked in and as compiled in, and its check run for
/// real in a build's sandbox.
@Suite struct RosettaModuleTests {
  static let app = Repo.root.appending(path: "Modules/rosetta/Install Rosetta.app")
  static let program = app.appending(path: "Contents/MacOS/Install Rosetta")

  /// Catches the helper's sources changed without it being built again.
  /// @see docs/modules/rosetta.md § "The helper" - it's built by a script when wrappa is, and ships prebuilt in the module
  @Test func theHelperIsCurrent() async throws {
    let script = Repo.root.appending(path: "Scripts/rebuild-rosetta-helper")
    let result = try await runProgram("/bin/zsh", [script.path(percentEncoded: false), "--check"])
    #expect(
      result.status == 0,
      "\(result.errorOutput)(Scripts/regenerate runs it, and the rebuilds after it)")
  }

  /// macOS offers Rosetta only for an app whose code is all x86_64.
  /// @see docs/modules/rosetta.md § "Why a module, and not an x86_64 app" - a tiny x86_64-only app
  @Test func theHelpersProgramIsX86_64Only() throws {
    let data = try Data(contentsOf: Self.program)
    #expect(data.count > 32)
    // A thin Mach-O (not a fat file): MH_MAGIC_64, then CPU_TYPE_X86_64.
    let magic = data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    let cpu = data.dropFirst(4).prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    #expect(magic == 0xfeed_facf)
    #expect(cpu == 0x0100_0007)
    // Small, as it does nothing.
    #expect(data.count < 64 * 1024)
  }

  /// @see docs/modules/rosetta.md § "The helper" - it isn't a slice of a system program such as /usr/bin/true
  @Test func theHelperIsNoSliceOfASystemProgram() throws {
    let helper = try Data(contentsOf: Self.program)
    for system in ["/usr/bin/true", "/usr/bin/false", "/usr/bin/arch"] {
      let data = try Data(contentsOf: URL(fileURLWithPath: system))
      #expect(data.range(of: helper) == nil, "the helper is part of \(system)")
    }
  }

  /// @see docs/modules/rosetta.md § "The helper" - it's a background app (LSUIElement)
  @Test func theHelperIsABackgroundApp() throws {
    let data = try Data(contentsOf: Self.app.appending(path: "Contents/Info.plist"))
    let plist = try #require(
      try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    #expect(plist["CFBundleExecutable"] as? String == "Install Rosetta")
    #expect(plist["CFBundlePackageType"] as? String == "APPL")
    #expect(plist["LSUIElement"] as? Bool == true)
  }

  /// On a Mac with Rosetta, the build's check passes in the step's sandbox: a build
  /// with ROSETTA::REQUIRE, no stand-in, succeeds. Skipped where this Mac can't run x86_64
  /// code, as nothing a test does may install Rosetta.
  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - on Apple silicon it also checks that the Mac that builds has Rosetta (arch -x86_64 /usr/bin/true)
  @Test(.enabled { await RosettaInstaller.runsIntelCode() })
  func theBuildsCheckPassesInItsSandbox() async throws {
    let folder = try temporaryFolder("rosetta-real-check")
    defer { FixtureTree.remove(folder) }
    try """
    USE rosetta
    APP --default-id=com.example.rosetta-real-check
    ROSETTA::REQUIRE
    LAUNCH /usr/bin/true
    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    var configuration = Configuration(
      coreModules: [Rosetta.self], caches: .isolated(at: folder.appending(path: "caches")),
      resourceFolder: try builtProductsFolder())
    configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
    let wrappa = try Wrappa(configuration: configuration)
    var request = BuildRequest(file: folder.appending(path: "app.wap"))
    request.destination = .init(folder.appending(path: "Out/Built.app"))
    _ = try await wrappa.startBuild(request).result
    await wrappa.endHandlers()
    let built = folder.appending(path: "Out/Built.app/Contents/" + RosettaInstaller.helperPath)
    #expect(FileManager.default.fileExists(atPath: built.path(percentEncoded: false)))
  }
}
