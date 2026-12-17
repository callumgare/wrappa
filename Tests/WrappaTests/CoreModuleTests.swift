import Foundation
import Testing
import WrappaCoreModules
import WrappaExtensionKit
import WrappaPlanner
import WrappaRosetta
import WrappaTestSupport
import WrappaWine

@_spi(Testing) @testable import Wrappa

/// Core modules: their generated Swift, their `.wap` files, and what a program using wrappa
/// does with them outside a build.
@Suite struct CoreModuleTests {
  /// Catches a core module's `.wap` file or handlers changed without the Swift wrappa
  /// compiles them into written again, which would leave a plan naming one revision and
  /// the launcher serving another.
  /// @see docs/implementation-notes.md § "Core modules: generated Swift"
  @Test func theGeneratedSwiftIsCurrent() async throws {
    let script = Repo.root.appending(path: "Scripts/rebuild-core-modules")
    let result = try await runProgram("/bin/zsh", [script.path(percentEncoded: false), "--check"])
    #expect(
      result.status == 0, "\(result.errorOutput): run Scripts/rebuild-core-modules")
  }

  /// A core module's `.wap` file is compiled in as its file has it, whatever a raw string
  /// would read in it (`\#n`, `\#(x)`, `"""#`): testcore's has each.
  /// @see docs/implementation-notes.md § "Core modules: generated Swift"
  @Test func theEmbeddedWapFileIsItsFileExactly() throws {
    let file = Repo.root.appending(path: "Tests/CoreModules/testcore/testcore.wap")
    var text = try String(contentsOf: file, encoding: .utf8)
    #expect(text.contains(##"\#n"##) && text.contains(##"\#(x)"##) && text.contains(##""""#"##))
    if text.hasSuffix("\n") { text.removeLast() }
    #expect(Testcore.source.fileText == text)
  }

  /// A generated file no module writes any more (a removed or renamed module's) is stale
  /// too: `--check` fails on it, and writing removes it. Run on a copy of what the script
  /// reads and writes.
  /// @see docs/implementation-notes.md § "Core modules: generated Swift"
  @Test func theCheckFailsOnAGeneratedFileNoModuleWrites() async throws {
    let copy = try temporaryFolder("core-modules-script")
    defer { FixtureTree.remove(copy) }
    let manager = FileManager.default
    for path in ["Scripts", "Sources", "Tests/CoreModules", "Tests/WrappaTestcoreHandlers"]
      + ["Modules", "Package.swift", ".swift-format"]
    {
      let source = Repo.root.appending(path: path)
      guard manager.fileExists(atPath: source.path(percentEncoded: false)) else { continue }
      let target = copy.appending(path: path)
      try manager.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.copyItem(at: source, to: target)
    }
    let script = copy.appending(path: "Scripts/rebuild-core-modules").path(percentEncoded: false)
    #expect(try await runProgram("/bin/zsh", [script, "--check"]).status == 0)

    let gone = [
      "Sources/Wrappa/CoreModules/Gone.swift", "Sources/WrappaRenamed/Renamed.swift",
    ]
    for path in gone {
      let file = copy.appending(path: path)
      try manager.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try "// Written by Scripts/rebuild-core-modules from Modules/renamed. Don't edit.\n"
        .write(to: file, atomically: true, encoding: .utf8)
    }
    let checked = try await runProgram("/bin/zsh", [script, "--check"])
    #expect(checked.status != 0)
    for path in gone { #expect(checked.errorOutput.contains(path), "\(checked.errorOutput)") }

    #expect(try await runProgram("/bin/zsh", [script]).status == 0)
    for path in gone {
      #expect(!manager.fileExists(atPath: copy.appending(path: path).path(percentEncoded: false)))
    }
    #expect(try await runProgram("/bin/zsh", [script, "--check"]).status == 0)
  }

  /// Every core module the program has lints clean, imported by its name alone: each in the
  /// launcher's table, which the script writes from every module's folder.
  /// @see docs/modules/overview.md § "Core modules"
  @Test(arguments: CoreModuleTable.handlers.sets.map(\.module))
  func eachCoreModuleLintsClean(module name: String) async throws {
    // The CoreModule type of each module in the table: one missing here fails, so a new
    // module is never left unlinted.
    let modules: [String: any CoreModule.Type] = [
      "testcore": Testcore.self, "rosetta": Rosetta.self, "wine": Wine.self,
    ]
    let module = try #require(modules[name], "add \(name)'s CoreModule type here").source
    let folder = try temporaryFolder("core-lint")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "app.wap")
    try
      "USE \(module.name)\nAPP --default-id=com.example.core\nRUN /usr/bin/true\nLAUNCH /usr/bin/true\n"
      .write(to: file, atomically: true, encoding: .utf8)
    var configuration = Configuration(
      coreModules: [try #require(modules[name])],
      caches: .isolated(at: folder.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    let wrappa = try Wrappa(configuration: configuration)
    let report = try await wrappa.lint(BuildRequest(file: file))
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
    #expect(tools.map(\.name) == ["echo", "fail"])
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

  /// A name of no core module lists those wrappa ships, never one only tests have.
  /// @see docs/check-ids.md § "`unknown-module`"
  @Test func aNameOfNoCoreModuleListsTheShippedOnes() {
    let message = CoreModuleNames.notImported("rossetta", at: nil).message
    #expect(message.contains("(wrappa's are rosetta, wine)"))
    #expect(!message.contains("testcore"))
  }

  /// A core module brings those it uses, each once.
  /// @see docs/swift-api.md § "Configuring" - a core module brings the core modules it uses
  @Test func aCoreModuleBringsThoseItUses() {
    #expect(Array(CoreModuleSource.included([Testcore.self, Testcore.self]).keys) == ["testcore"])
  }

  /// The wine module's stages are its table of versions, each installing its own.
  /// @see docs/modules/wine.md § "Wine in the app" - the module has a stage for each version
  @Test func theWineModuleHasAStageForEachVersion() throws {
    let module = Repo.root.appending(path: "Modules/wine")
    let table = try JSONSerialization.jsonObject(
      with: Data(contentsOf: module.appending(path: "data/versions.json")))
    let ids = try #require(table as? [[String: Any]]).compactMap { $0["id"] as? String }
    #expect(!ids.isEmpty)
    let text = try String(contentsOf: module.appending(path: "wine.wap"), encoding: .utf8)
    let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    var stages: [String: [String]] = [:]
    var current: String?
    for line in lines {
      if line.hasPrefix("STAGE ") {
        current = String(line.dropFirst("STAGE ".count))
        stages[current!] = []
      } else if line == "END" {
        current = nil
      } else if let stage = current {
        stages[stage, default: []].append(line)
      }
    }
    #expect(Set(stages.keys) == Set(ids))
    for id in ids {
      #expect(stages[id] == ["INSTALL --version=\(id)"], "the stage \(id)")
    }
  }
}
