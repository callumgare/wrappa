import Foundation
import Testing
import WrappaTestSupport

/// Each core module's `module.json` against the package: its handlers' target, and what its
/// revision covers.
@Suite struct CoreModuleManifestTests {
  /// A core module's folder: its name and its `module.json`.
  struct Manifest {
    var name: String
    var folder: String
    var handlers: String
    var revisionSources: [String]
  }

  static func manifests() throws -> [Manifest] {
    var found: [Manifest] = []
    for parent in ["Modules", "Tests/CoreModules"] {
      let folder = Repo.root.appending(path: parent)
      let names = try FileManager.default.contentsOfDirectory(
        atPath: folder.path(percentEncoded: false))
      for name in names.sorted() where !name.hasPrefix(".") {
        let data = try Data(contentsOf: folder.appending(path: "\(name)/module.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        found.append(
          Manifest(
            name: name, folder: "\(parent)/\(name)",
            handlers: try #require(json["handlers"] as? String, "\(name) names its handlers"),
            revisionSources: json["revision-sources"] as? [String] ?? []))
      }
    }
    return found
  }

  /// A module's revision changes with anything its handlers are compiled from: every
  /// target in this package its handler target depends on, directly or not, is among the
  /// folders `revision-sources` names, so the list can't fall behind Package.swift.
  /// @see docs/implementation-notes.md § "Core modules: generated Swift"
  @Test func aCoreModulesRevisionCoversWhatItsHandlersAreCompiledFrom() async throws {
    let package = try await DescribedPackage.root.value
    let manifests = try Self.manifests()
    #expect(manifests.contains { $0.name == "testcore" })
    for manifest in manifests {
      let target = try #require(
        package.paths.first { $0.value == manifest.handlers }?.key,
        "\(manifest.folder)/module.json's handlers, \(manifest.handlers), is no target's folder")
      for dependency in package.closure(of: target).sorted() where dependency != target {
        let path = try #require(package.paths[dependency])
        let missing =
          "\(manifest.name)'s handlers are compiled against \(dependency), at \(path), which "
          + "its module.json's revision-sources leaves out"
        #expect(
          manifest.revisionSources.contains { path == $0 || path.hasPrefix($0 + "/") },
          "\(missing)")
      }
    }
  }

  /// The launcher's revision covers everything it's built from: `Scripts/rebuild-launcher`
  /// lists exactly the folders of the launcher's target and every target it depends on,
  /// a core module's handlers and their library among them.
  @Test func theLaunchersRevisionCoversWhatItsBuiltFrom() async throws {
    let package = try await DescribedPackage.root.value
    let script = try String(
      contentsOf: Repo.root.appending(path: "Scripts/rebuild-launcher"), encoding: .utf8)
    let list = try #require(
      script.firstRange(of: "source_folders=(").map { script[$0.upperBound...] })
    let listed = Set(
      list.prefix { $0 != ")" }.split(whereSeparator: \.isWhitespace).map(String.init))
    let built = Set(
      try package.closure(of: "wrappa-launcher").map { try #require(package.paths[$0]) })
    #expect(
      listed == built, "missing \(built.subtracting(listed)), extra \(listed.subtracting(built))")
  }

  /// A module wrappa ships has its handlers in a target named for it,
  /// `Wrappa<Name>Handlers`, under `Sources/`.
  /// @see docs/implementation-notes.md § "Core modules: generated Swift"
  @Test func aShippedModulesHandlersAreItsNamedTarget() throws {
    let shipped = try Self.manifests().filter { $0.folder.hasPrefix("Modules/") }
    #expect(shipped.contains { $0.name == "wine" })
    for manifest in shipped {
      let type = manifest.name.split(separator: "-").map {
        $0.prefix(1).uppercased() + $0.dropFirst()
      }
      .joined()
      #expect(manifest.handlers == "Sources/Wrappa\(type)Handlers", "\(manifest.folder)")
    }
  }
}
