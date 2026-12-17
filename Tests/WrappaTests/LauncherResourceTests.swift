import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// The folder the tests were built into, which holds the package's resource bundles: the
/// nearest folder above the test binary with the launcher's resource bundle in it.
func builtProductsFolder() throws -> URL {
  var info = Dl_info()
  let found = dladdr(#dsohandle, &info) != 0
  let path = try #require(found ? info.dli_fname : nil, "can't find the test binary")
  var folder = URL(fileURLWithPath: String(cString: path)).deletingLastPathComponent()
  for _ in 0..<5 {
    let bundle = folder.appending(path: LauncherResource.bundleName)
    if FileManager.default.fileExists(atPath: bundle.path(percentEncoded: false)) {
      return folder
    }
    folder.deleteLastPathComponent()
  }
  Issue.record("no \(LauncherResource.bundleName) above \(String(cString: path))")
  throw CancellationError()
}

/// The launcher the `Wrappa` product ships, as `swift test` copied it.
func bundledLauncher() throws -> URL {
  try LauncherResource.locate(override: builtProductsFolder())
}

/// The launcher ships compiled, as a resource of the `Wrappa` product, and is kept in step
/// with the library.
///
/// @see docs/implementation-notes.md § "The package's layers" - the launcher ships compiled.
@Suite struct LauncherResourceTests {
  /// Catches the launcher's sources changed without a rebuild.
  @Test func theSourcesHashToTheRecordedRevision() async throws {
    let script = Repo.root.appending(path: "Scripts/rebuild-launcher")
    let result = try await runProgram(
      "/bin/zsh", [script.path(percentEncoded: false), "--hash"])
    #expect(result.status == 0, "\(result.errorOutput)")
    let hash = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(
      hash == LauncherResource.expectedRevision,
      "the launcher's sources changed: run Scripts/rebuild-launcher")
  }

  /// Catches a bundled binary that doesn't match the library.
  @Test func theBundledLauncherReportsTheLibrarysRevision() throws {
    let launcher = try bundledLauncher()
    #expect(try LauncherResource.revision(of: launcher) == LauncherResource.expectedRevision)
  }

  @Test func theBundledLauncherIsUniversal() async throws {
    let launcher = try bundledLauncher()
    // lipo is a developer tool: fine in a test, never in wrappa itself.
    let result = try await runProgram(
      "/usr/bin/lipo", ["-archs", launcher.path(percentEncoded: false)])
    #expect(result.status == 0, "\(result.errorOutput)")
    let architectures = Set(result.output.split(whereSeparator: \.isWhitespace).map(String.init))
    #expect(architectures == ["arm64", "x86_64"])
  }

  /// @see docs/goals-and-principles.md § "Works on a standard macOS install"
  @Test func theBundledLauncherLinksOnlyMacOSsOwnLibraries() async throws {
    let libraries = try await linkedLibraries(of: bundledLauncher())
    #expect(!libraries.isEmpty)
    for library in libraries {
      #expect(
        library.hasPrefix("/System/") || library.hasPrefix("/usr/lib/"),
        "the launcher links \(library)")
    }
  }

  /// The launcher the product ships runs a launch, as the debug-built one the other
  /// tests run does: a smoke test, so a stale or broken bundled binary can't hide behind
  /// the debug one.
  @Test func theBundledLauncherRunsALaunchHeadless() async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool"), bundled: true)
    defer { app.remove() }
    try app.writeTool(#"echo ran > "$RECORD"; exit 3"#)
    let result = try await app.run()
    #expect(result.status == 3, "\(result.errorOutput)")
    #expect(try app.recorded() == ["ran"])
    #expect(app.errorShown()?.contains("status 3") == true)
  }

  /// The bundled binary keeps the mode `.copy` was given it, so a build can copy it in.
  @Test func theBundledLauncherIsExecutable() throws {
    let launcher = try bundledLauncher()
    let attributes = try FileManager.default.attributesOfItem(
      atPath: launcher.path(percentEncoded: false))
    let mode = try #require(attributes[.posixPermissions] as? Int)
    #expect(mode & 0o777 == 0o755)
  }

  /// wrappa throws a typed error when it can't find the resource bundle.
  @Test func aMissingResourceBundleIsATypedErrorNamingWhereItLooked() throws {
    let empty = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-no-launcher-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: empty) }
    do {
      _ = try LauncherResource.locate(override: empty)
      Issue.record("found a launcher in an empty folder")
    } catch LauncherResourceError.notFound(let searched) {
      #expect(searched.last == empty)
    }
  }

  @Test func theOverrideIsSearchedLast() throws {
    let override = URL(fileURLWithPath: "/nonexistent/wrappa-resources", isDirectory: true)
    let folders = LauncherResource.foldersToSearch(override: override)
    #expect(folders.last == override)
    #expect(folders.count >= 2)
  }
}

/// The generic app icon, compiled from assets/GenericWrappIcon.icon by
/// Scripts/rebuild-icon, is current with its source.
@Test func theCompiledIconIsCurrent() async throws {
  let result = try await runProgram(
    Repo.root.appending(path: "Scripts/rebuild-icon").path(percentEncoded: false), ["--check"])
  #expect(result.status == 0, "\(result.errorOutput)")
}
