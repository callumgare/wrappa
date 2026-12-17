import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaPlanner

/// Needs a handler answers as a step is built, checked as planning checks them.
/// @see docs/extensions/extension-protocol.md § "What it needs"
@Suite struct WhenBuiltNeedsTests {
  private let needs: JSONValue = .object([
    "fs-access": .array([.object(["path": .string("/etc/hosts")])])
  ])

  /// A path nothing allows is refused, saying it may be allowed itself or by its folder.
  /// @see docs/isolation.md § "Allowed paths" - each is a folder or a file
  @Test func aPathNotAllowedSaysToAllowItOrItsFolder() throws {
    do {
      _ = try PlannedHandling.checkedWhenBuilt(
        needs, access: Access(), folder: URL(fileURLWithPath: "/tmp"))
      Issue.record("a need nothing allows was accepted")
    } catch {
      #expect(error.description.contains("/etc/hosts"))
      #expect(error.description.contains("allow it or its folder (--allow-path)"))
    }
  }

  /// The same path, allowed, is kept.
  @Test func anAllowedPathIsKept() throws {
    let checked = try PlannedHandling.checkedWhenBuilt(
      needs, access: Access(paths: ["/etc/hosts"]), folder: URL(fileURLWithPath: "/tmp"))
    #expect(checked["fs-access"]?.arrayValue?.first?["path"] == .string("/etc/hosts"))
  }
}
