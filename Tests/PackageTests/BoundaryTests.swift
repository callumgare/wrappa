import Foundation
import Testing
import WrappaTestSupport

/// The package's targets are split by who needs them.
@Suite(.serialized) struct BoundaryTests {
  static let package = Result { try DescribedPackage.root() }

  /// @see docs/implementation-notes.md § "The package's layers" - the launcher links
  /// `WrappaExecutor` and core modules' instruction code only.
  @Test func theLauncherCarriesNoParserOrPlanner() throws {
    let package = try Self.package.get()
    let closure = package.closure(of: "wrappa-launcher")
    #expect(
      closure == [
        "wrappa-launcher", "WrappaLaunch", "WrappaExecutor", "WrappaCoreInstructions",
        "WrappaExtensionKit", "WrappaValues", "WrappaRuntime", "CWrappaSystem",
        "WrappaLauncherRevision",
      ])
    #expect(!closure.contains("WrappaSyntax"))
    #expect(!closure.contains("WrappaPlanner"))
    #expect(!closure.contains("Wrappa"))
  }

  /// What the planner and the launcher both compute needs neither the parser nor the
  /// planner: it carries its own place in a Wrappfile.
  @Test func theValuesNeedOnlyTheExtensionKit() throws {
    let package = try Self.package.get()
    #expect(package.closure(of: "WrappaValues") == ["WrappaValues", "WrappaExtensionKit"])
  }

  /// AppKit stays in the launcher's own target: the launch's logic, what runs steps and the
  /// values beside them never import it, so they're tested without windows.
  @Test func onlyTheLauncherTargetMayUseAppKit() throws {
    let package = try Self.package.get()
    for target in ["WrappaLaunch", "WrappaExecutor", "WrappaValues", "WrappaRuntime"] {
      let folder = Repo.root.appending(path: try #require(package.paths[target]))
      for file in try swiftFiles(in: folder) {
        let text = try String(contentsOf: file, encoding: .utf8)
        // Cocoa and SwiftUI bring AppKit with them.
        for framework in ["AppKit", "Cocoa", "SwiftUI"] {
          #expect(
            !text.contains("import \(framework)"),
            "\(target)'s \(file.lastPathComponent) imports \(framework)")
        }
      }
    }
  }

  /// `CWrappaSystem` declares macOS's own C libraries and depends on nothing; the
  /// launcher may link it, as everything it links is in `/usr/lib` (the launcher's
  /// linked libraries are checked in LauncherResourceTests).
  @Test func theSystemDeclarationsStandAlone() throws {
    let package = try Self.package.get()
    #expect(package.closure(of: "CWrappaSystem") == ["CWrappaSystem"])
    #expect(package.closure(of: "wrappa-launcher").contains("CWrappaSystem"))
  }

  /// @see docs/swift-api.md § "WrappaRuntime"
  @Test func theRuntimeNeedsNoPlannerAndNoAppKit() throws {
    let package = try Self.package.get()
    #expect(package.closure(of: "WrappaRuntime") == ["WrappaRuntime"])
    let folder = Repo.root.appending(path: try #require(package.paths["WrappaRuntime"]))
    for file in try swiftFiles(in: folder) {
      let text = try String(contentsOf: file, encoding: .utf8)
      // Cocoa and SwiftUI bring AppKit with them.
      for framework in ["AppKit", "Cocoa", "SwiftUI"] {
        #expect(
          !text.contains("import \(framework)"),
          "\(file.lastPathComponent) imports \(framework)")
      }
    }
  }

  /// @see docs/swift-api.md § "Where it lives" - the public products.
  @Test func onlyThePublicTargetsAreProducts() throws {
    let package = try Self.package.get()
    #expect(package.productMemberships["WrappaTestSupport"] == [])
    #expect(package.productMemberships["WrappaRuntime"]?.contains("WrappaRuntime") == true)
    #expect(package.productMemberships["Wrappa"]?.contains("Wrappa") == true)
    #expect(
      package.productMemberships["WrappaExtensionKit"]?.contains("WrappaExtensionKit") == true)
  }

  /// The test handler and its kit types are the tests' alone: in no library, only the
  /// test executables' own implicit products, which `swift test` builds beside the tests.
  @Test func theTestHandlerIsNeverAProduct() throws {
    let package = try Self.package.get()
    let testExecutables: Set = ["wrappa-test-handler", "wrappa-test-helper"]
    for target in ["wrappa-test-handler", "WrappaTestHandlerTypes", "wrappa-test-helper"] {
      let memberships = try #require(package.productMemberships[target], "\(target) is a target")
      #expect(
        Set(memberships).isSubset(of: testExecutables), "\(target) is in \(memberships)")
    }
  }

  /// @see docs/swift-api.md § "Where it lives" - the kit depends on none of wrappa's other
  /// targets, and on Foundation alone
  @Test func theExtensionKitStandsAlone() throws {
    let package = try Self.package.get()
    #expect(package.closure(of: "WrappaExtensionKit") == ["WrappaExtensionKit"])
    let folder = Repo.root.appending(path: try #require(package.paths["WrappaExtensionKit"]))
    for file in try swiftFiles(in: folder) {
      let text = try String(contentsOf: file, encoding: .utf8)
      for line in text.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("import ") || trimmed.contains(" import ") else { continue }
        #expect(
          trimmed.hasSuffix(" Foundation") || trimmed.hasSuffix(" Darwin"),
          "\(file.lastPathComponent): \(trimmed)")
      }
    }
  }
}

func swiftFiles(in folder: URL) throws -> [URL] {
  guard
    let enumerator = FileManager.default.enumerator(
      at: folder, includingPropertiesForKeys: nil)
  else { return [] }
  return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
}
