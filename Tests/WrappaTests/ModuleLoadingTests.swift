import CryptoKit
import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// @see docs/modules/overview.md § "Importing"
@Suite struct ModuleLoadingTests {
  /// A chain of modules longer than wrappa reads is refused, never a crash.
  /// @see docs/check-ids.md § "`too-deep`"
  @Test func aLongChainOfImportsIsRefusedNotACrash() async throws {
    var files: [String: String] = [:]
    for index in 0..<80 { files["m\(index).wap"] = "USE ./m\(index + 1).wap\n" }
    files["m80.wap"] = "CONST x = 1\n"
    let flow = try FlowCase("USE ./m0.wap\nRUN true\nLAUNCH /usr/bin/true", files: files)
    defer { flow.remove() }
    #expect(try await flow.lint().contains { $0.hasPrefix("too-deep@") })
  }

  /// Every USE of a file is checked against its own --checksum, the file read once.
  @Test func everyUseIsCheckedAgainstItsChecksum() async throws {
    let module = "CONST x = 1\n"
    let hash = SHA256.hash(data: Data(module.utf8)).map { String(format: "%02x", $0) }.joined()
    var flow = try FlowCase(
      """
      USE --checksum=sha256:\(hash) ./m/a.wap
      USE --checksum=sha256:0000 ./m/a.wap AS b
      RUN true
      LAUNCH /usr/bin/true
      """, files: ["m/a.wap": module])
    defer { flow.remove() }
    flow.request.access.paths = []
    #expect(try await flow.lint() == ["checksum-mismatch@2"])
  }

  /// A module not allowed is said the same whether or not it's there, and isn't read.
  @Test func aModuleNotAllowedIsntLookedAt() async throws {
    var flow = try FlowCase(
      "USE ./there.wap\nUSE ./missing.wap\nRUN true\nLAUNCH /usr/bin/true",
      files: ["there.wap": "CONST x = 1\n"])
    defer { flow.remove() }
    flow.request.access.paths = []
    #expect(try await flow.lint() == ["path-not-allowed@1", "path-not-allowed@2"])
  }

  /// A module not allowed is told it may be allowed itself or by its folder.
  /// @see docs/isolation.md § "Allowed paths" - each is a folder or a file
  @Test func aModuleNotAllowedSaysToAllowItOrItsFolder() async throws {
    var flow = try FlowCase(
      "USE ./there.wap\nRUN true\nLAUNCH /usr/bin/true", files: ["there.wap": "CONST x = 1\n"])
    defer { flow.remove() }
    flow.request.access.paths = []
    let problems = try await flow.wrappa.lint(flow.request).problems
    #expect(problems.map(\.check) == ["path-not-allowed"])
    #expect(problems.first?.message.contains("allow it or its folder (--allow-path)") == true)
  }

  /// @see docs/modules/overview.md § "Its name" - its file's name, as written
  @Test func aModuleIsNamedAfterThePathAsWrittenNotWhereALinkLeads() async throws {
    var flow = try FlowCase(
      "USE ./mods/link.wap\nAPP --default-id=a.b",
      files: ["mods/eng.wap": "STAGE base\n  RUN true\n  LAUNCH /usr/bin/true\nEND\n"])
    defer { flow.remove() }
    try FileManager.default.createSymbolicLink(
      atPath: flow.folder.appending(path: "mods/link.wap").path(percentEncoded: false),
      withDestinationPath: "eng.wap")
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
      files: ["mods/eng.wap": Self.engine, "mods/wine.wap": "USE ./eng.wap\n"])
    defer { flow.remove() }
    flow.request.target = target
    let planned = try await flow.plan()
    return planned.plan?.target ?? planned.problems.joined()
  }

  /// @see docs/building/planning.md § "The run order" - named as the target's `.wap` file calls
  /// it, whatever order its imports are read in, by any of its names
  @Test func aModulesStageIsFoundByAnyOfItsNamesAndShownByTheShortest() async throws {
    let wineFirst = "USE ./mods/wine.wap\nUSE ./mods/eng.wap\nAPP --default-id=a.b"
    let engFirst = "USE ./mods/eng.wap\nUSE ./mods/wine.wap\nAPP --default-id=a.b"
    #expect(try await target(wineFirst, "eng::base") == "eng::base")
    #expect(try await target(engFirst, "eng::base") == "eng::base")
    #expect(try await target(wineFirst, "wine::eng::base") == "eng::base")
    let named = "USE ./mods/eng.wap AS e2\nAPP --default-id=a.b"
    #expect(try await target(named, "e2::base") == "e2::base")
  }
}
