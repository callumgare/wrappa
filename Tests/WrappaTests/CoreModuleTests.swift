import Foundation
import Testing
import WrappaExtensionKit
import WrappaRosetta
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// Core modules: their generated Swift, their Wrappfiles, and what a program using wrappa
/// does with them outside a build.
@Suite struct CoreModuleTests {
  /// Catches a core module's Wrappfile or handlers changed without the Swift wrappa
  /// compiles them into written again, which would leave a plan naming one revision and
  /// the launcher serving another.
  /// @see docs/implementation-notes.md § "Core modules: generated Swift"
  @Test func theGeneratedSwiftIsCurrent() throws {
    let script = Repo.root.appending(path: "Scripts/rebuild-core-modules")
    let result = try runProgram("/bin/zsh", [script.path(percentEncoded: false), "--check"])
    #expect(
      result.status == 0, "\(result.errorOutput): run Scripts/rebuild-core-modules")
  }

  /// Every core module the program has lints clean, imported by its name alone.
  /// @see docs/modules/overview.md § "Core modules"
  @Test(arguments: ["testcore", "rosetta"])
  func eachCoreModuleLintsClean(module name: String) async throws {
    let modules: [String: any CoreModule.Type] = [
      "testcore": Testcore.self, "rosetta": Rosetta.self,
    ]
    let module = try #require(modules[name]).source
    let folder = try temporaryFolder("core-lint")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Wrappfile")
    try
      "USE \(module.name)\nAPP --default-id=com.example.core\nRUN /usr/bin/true\nLAUNCH /usr/bin/true\n"
      .write(to: file, atomically: true, encoding: .utf8)
    var configuration = Configuration(
      coreModules: [try #require(modules[name])],
      caches: .isolated(at: folder.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    let wrappa = try Wrappa(configuration: configuration)
    let report = try await wrappa.lint(BuildRequest(wrappfile: file))
    await wrappa.endHandlers()
    #expect(report.problems.map(\.message) == [])
  }

  /// A core module's tools are listed and run by its name, as `wrappa module testcore`
  /// does, served in-process.
  /// @see docs/extensions/extension-points.md § "REGISTER TOOL"
  /// @see docs/modules/overview.md § "Core modules"
  @Test func aCoreModulesToolsAreListedAndRun() async throws {
    let caches = try temporaryFolder("core-tool-caches")
    defer { FixtureTree.remove(caches) }
    var configuration = Configuration(coreModules: [Testcore.self], caches: .isolated(at: caches))
    configuration.roots = try fixtureRoots(under: caches.appending(path: "roots"))
    let wrappa = try Wrappa(configuration: configuration)
    let tools = try await wrappa.modules.tools(of: .core("testcore"))
    #expect(tools.map(\.name) == ["echo"])
    let value = try await wrappa.modules.runTool(
      "echo", of: .core("testcore"), commandLine: ["--shout", "hello"],
      currentFolder: caches)
    #expect(value == .string("HELLO"))
  }

  /// A core module the program doesn't include fails, saying so, as a `USE` of it does.
  /// @see docs/modules/overview.md § "Core modules" - a USE of one the program doesn't include fails unknown-module, saying so
  @Test func aCoreModuleNotIncludedIsUnknown() async throws {
    let caches = try temporaryFolder("core-tool-caches")
    defer { FixtureTree.remove(caches) }
    let wrappa = try Wrappa(configuration: Configuration(caches: .isolated(at: caches)))
    do {
      _ = try await wrappa.modules.tools(of: .core("testcore"))
      Issue.record("listed the tools of a core module the program doesn't include")
    } catch let error as WrappaError {
      #expect(error.problems.map(\.check) == ["unknown-module"])
      #expect(error.problems.first?.message.contains("doesn't include") == true)
    }
  }

  /// A core module brings those it uses, each once.
  /// @see docs/swift-api.md § "Configuring" - a core module brings the core modules it uses
  @Test func aCoreModuleBringsThoseItUses() {
    #expect(Array(CoreModuleSource.included([Testcore.self, Testcore.self]).keys) == ["testcore"])
  }
}
