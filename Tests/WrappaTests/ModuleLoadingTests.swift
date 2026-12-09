import CryptoKit
import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// @see docs/modules/overview.md § "Importing"
@Suite struct ModuleLoadingTests {
  /// A chain of modules longer than wrappa reads is refused, never a crash.
  /// @see docs/cli.md § "Check ids" - too-deep
  @Test func aLongChainOfImportsIsRefusedNotACrash() async throws {
    var files: [String: String] = [:]
    for index in 0..<80 { files["m\(index).wrappfile"] = "USE ./m\(index + 1).wrappfile\n" }
    files["m80.wrappfile"] = "CONST x = 1\n"
    let flow = try FlowCase("USE ./m0.wrappfile\nRUN true\nLAUNCH /usr/bin/true", files: files)
    defer { flow.remove() }
    #expect(try await flow.lint().contains { $0.hasPrefix("too-deep@") })
  }

  /// Every USE of a file is checked against its own --checksum, the file read once.
  @Test func everyUseIsCheckedAgainstItsChecksum() async throws {
    let module = "CONST x = 1\n"
    let hash = SHA256.hash(data: Data(module.utf8)).map { String(format: "%02x", $0) }.joined()
    var flow = try FlowCase(
      """
      USE --checksum=sha256:\(hash) ./m/a.wrappfile
      USE --checksum=sha256:0000 ./m/a.wrappfile AS b
      RUN true
      LAUNCH /usr/bin/true
      """, files: ["m/a.wrappfile": module])
    defer { flow.remove() }
    flow.request.access.paths = []
    #expect(try await flow.lint() == ["checksum-mismatch@2"])
  }

  /// A module not allowed is said the same whether or not it's there, and isn't read.
  @Test func aModuleNotAllowedIsntLookedAt() async throws {
    var flow = try FlowCase(
      "USE ./there.wrappfile\nUSE ./missing.wrappfile\nRUN true\nLAUNCH /usr/bin/true",
      files: ["there.wrappfile": "CONST x = 1\n"])
    defer { flow.remove() }
    flow.request.access.paths = []
    #expect(try await flow.lint() == ["path-not-allowed@1", "path-not-allowed@2"])
  }

  /// @see docs/modules/overview.md § "Its name" - its file's name, as written
  @Test func aModuleIsNamedAfterThePathAsWrittenNotWhereALinkLeads() async throws {
    var flow = try FlowCase(
      "USE ./mods/link.wrappfile\nAPP --default-id=a.b",
      files: ["mods/eng.wrappfile": "STAGE base\n  RUN true\n  LAUNCH /usr/bin/true\nEND\n"])
    defer { flow.remove() }
    try FileManager.default.createSymbolicLink(
      atPath: flow.folder.appending(path: "mods/link.wrappfile").path(percentEncoded: false),
      withDestinationPath: "eng.wrappfile")
    flow.request.target = "link::base"
    #expect(try await flow.plan().plan?.target == "link::base")
  }
}

/// @see docs/modules/overview.md § "Its namespace" - names nest
@Suite struct ModuleNameTests {
  static let engine = "STAGE base\n  RUN true\n  LAUNCH /usr/bin/true\nEND\n"

  private func target(_ text: String, _ target: String) async throws -> String? {
    var flow = try FlowCase(
      text,
      files: ["mods/eng.wrappfile": Self.engine, "mods/wine.wrappfile": "USE ./eng.wrappfile\n"])
    defer { flow.remove() }
    flow.request.target = target
    let planned = try await flow.plan()
    return planned.plan?.target ?? planned.problems.joined()
  }

  /// @see docs/building/planning.md § "Its schema" - named as the target's Wrappfile calls
  /// it, whatever order its imports are read in, by any of its names
  @Test func aModulesStageIsFoundByAnyOfItsNamesAndShownByTheShortest() async throws {
    let wineFirst = "USE ./mods/wine.wrappfile\nUSE ./mods/eng.wrappfile\nAPP --default-id=a.b"
    let engFirst = "USE ./mods/eng.wrappfile\nUSE ./mods/wine.wrappfile\nAPP --default-id=a.b"
    #expect(try await target(wineFirst, "eng::base") == "eng::base")
    #expect(try await target(engFirst, "eng::base") == "eng::base")
    #expect(try await target(wineFirst, "wine::eng::base") == "eng::base")
    let named = "USE ./mods/eng.wrappfile AS e2\nAPP --default-id=a.b"
    #expect(try await target(named, "e2::base") == "e2::base")
  }
}
