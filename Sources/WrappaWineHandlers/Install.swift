import Foundation
import WineKit
import WrappaExtensionKit

/// The versions the module offers: its `versions.json`, newest first
/// (docs/modules/wine.md § "Versions and their features" - the table is the module's
/// versions.json).
enum WineVersions {
  /// The table compiled in, from `Modules/wine/data/versions.json`.
  static let builtIn: [WineVersion] = {
    guard let file = WineData.files.first(where: { $0.path == "versions.json" }),
      let data = Data(base64Encoded: file.base64),
      let versions = try? JSONDecoder().decode([WineVersion].self, from: data)
    else { return [] }
    return versions
  }()

  /// The table, with a test's versions first when `WRAPPA_TEST_WINE_VERSIONS` gives some
  /// (docs/testing.md § "testcore and the modules' stand-ins").
  static func table(_ step: any StepContext) -> [WineVersion] {
    guard let text = WineTree.hook("WRAPPA_TEST_WINE_VERSIONS", step),
      let added = try? JSONDecoder().decode([WineVersion].self, from: Data(text.utf8))
    else { return builtIn }
    return added + builtIn
  }

  /// The version `--version` names, or without it the newest that isn't a preview.
  static func pick(_ id: String?, from table: [WineVersion]) throws -> WineVersion {
    if let id {
      if let version = table.first(where: { $0.id == id }) { return version }
      throw CoreRefusal(
        "wine-not-installed",
        "WINE::INSTALL has no Wine version \(id): the module offers "
          + table.map(\.id).joined(separator: ", "))
    }
    guard let newest = table.first(where: { !$0.preview }) else {
      throw CoreRefusal("wine-not-installed", "WINE::INSTALL has no version to offer")
    }
    return newest
  }
}

/// `WINE::INSTALL [--version=<version>]`: the version's build added by its URL and
/// checksum, Rosetta required, Wine's entitlements given, then the build laid into
/// `SharedSupport/wine` (docs/modules/wine.md § "Wine in the app").
struct Install: WrappaInstruction {
  static let keyword = "INSTALL"
  static let usableIn: Set<Use> = [.build]

  @Option(name: "version") var version: String?

  /// docs/modules/wine.md § "Wine in the app" - exactly, with one APP --entitlement each.
  static let entitlements = [
    "com.apple.security.cs.allow-unsigned-executable-memory",
    "com.apple.security.cs.allow-dyld-environment-variables",
    "com.apple.security.cs.disable-library-validation",
  ]

  /// Where the archive's one folder is unpacked, before it's laid in.
  static let unpacked = "SharedSupport/.wine-unpacked/"

  func body(_ step: any StepContext) async throws {
    let picked = try WineVersions.pick(version, from: WineVersions.table(step))
    guard let url = picked.url, let sha256 = picked.sha256 else {
      throw step.refuse("Wine \(picked.id) has no URL or checksum in the module's table")
    }
    try await step.add(
      url.absoluteString, to: Self.unpacked, checksum: "sha256:\(sha256)", unpack: true)
    try await step.call("ROSETTA::REQUIRE", options: [], arguments: [])
    try await step.call(
      "APP", options: Self.entitlements.map { CallOption("entitlement", .string($0)) },
      arguments: [])
    try await step.setWhenPlanned(WineState.version, to: .string(picked.id))
    try await step.setWhenPlanned(
      WineState.has, to: .array(picked.has.sorted().map { .string($0.rawValue) }))
    try await step.work("lay in Wine \(picked.id)") {
      try Self.layIn(try step.tree())
    }
  }

  /// The archive's one folder moved to `SharedSupport/wine`, `.wine-unpacked` removed.
  static func layIn(_ tree: URL) throws {
    let manager = FileManager.default
    let unpacked = tree.appending(path: Self.unpacked, directoryHint: .isDirectory)
    let folders = try manager.contentsOfDirectory(
      at: unpacked, includingPropertiesForKeys: [.isDirectoryKey]
    ).filter { !$0.lastPathComponent.hasPrefix(".") }
    guard folders.count == 1, let folder = folders.first,
      (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    else {
      throw Refusal(
        "Wine's archive should hold one folder, wine-<id>-macos-x86_64/, but holds "
          + (folders.isEmpty ? "nothing" : folders.map(\.lastPathComponent).joined(separator: ", "))
      )
    }
    let wine = tree.appending(path: "SharedSupport/wine", directoryHint: .isDirectory)
    if manager.fileExists(atPath: wine.path(percentEncoded: false)) {
      try manager.removeItem(at: wine)
    }
    try manager.moveItem(at: folder, to: wine)
    try manager.removeItem(at: unpacked)
  }
}
