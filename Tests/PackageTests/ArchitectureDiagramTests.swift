import Foundation
import Testing
import WrappaTestSupport

/// docs/architecture.md's diagram of the package's targets is drawn from `Package.swift`,
/// so it can't fall behind the package. `WRAPPA_UPDATE_ARCHITECTURE=1` rewrites it
/// (`Scripts/regenerate architecture`).
///
/// @see docs/documentation-tooling.md § "Single sources"
@Suite struct ArchitectureDiagramTests {
  static let start = "<!-- generated: targets (Scripts/regenerate architecture) -->"
  static let end = "<!-- end generated: targets -->"

  @Test func targetDiagramIsCurrent() async throws {
    let package = try await DescribedPackage.root.value
    let page = Repo.docs.appending(path: "architecture.md")
    let text = try String(contentsOf: page, encoding: .utf8)
    guard let from = text.range(of: Self.start), let to = text.range(of: Self.end),
      from.upperBound <= to.lowerBound
    else {
      Issue.record("docs/architecture.md has no \(Self.start) … \(Self.end) block")
      return
    }
    let drawn = "\n" + Self.diagram(of: package) + "\n"
    if ProcessInfo.processInfo.environment["WRAPPA_UPDATE_ARCHITECTURE"] == "1" {
      let updated = text.replacingCharacters(in: from.upperBound..<to.lowerBound, with: drawn)
      try updated.write(to: page, atomically: true, encoding: .utf8)
      return
    }
    #expect(
      String(text[from.upperBound..<to.lowerBound]) == drawn,
      "docs/architecture.md's target diagram is stale: run Scripts/regenerate architecture")
  }

  /// A Mermaid flowchart of every target that ships (none under `Tests/`), grouped by the
  /// half that links it: the builder's (`Wrappa`'s closure), the launcher's
  /// (`wrappa-launcher`'s), both, or neither (the core modules' libraries for callers).
  /// A dependency is drawn only where no other dependency of the same target reaches it.
  static func diagram(of package: DescribedPackage) -> String {
    let shipped = package.targetDependencies.keys
      .filter { !(package.paths[$0] ?? "").hasPrefix("Tests/") }
    let builder = package.closure(of: "Wrappa")
    let launcher = package.closure(of: "wrappa-launcher")
    let groups: [(id: String, title: String, members: [String])] = [
      (
        "builder", "The builder only",
        shipped.filter { builder.contains($0) && !launcher.contains($0) }
      ),
      (
        "both", "The builder and the launcher",
        shipped.filter { builder.contains($0) && launcher.contains($0) }
      ),
      (
        "launcher", "The launcher only",
        shipped.filter { !builder.contains($0) && launcher.contains($0) }
      ),
      (
        "callers", "Libraries for callers",
        shipped.filter { !builder.contains($0) && !launcher.contains($0) }
      ),
    ].map { ($0.0, $0.1, $0.2.sorted()) }
    var lines = ["```mermaid", "flowchart TB"]
    for group in groups where !group.members.isEmpty {
      lines.append("  subgraph \(group.id) [\"\(group.title)\"]")
      lines += group.members.map { "    \(node($0))[\"\($0)\"]" }
      lines.append("  end")
    }
    // An edge another path already implies is left out, so the drawing stays readable.
    for target in shipped.sorted() {
      let direct = (package.targetDependencies[target] ?? []).filter { shipped.contains($0) }
      for dependency in direct.sorted()
      where !direct.contains(where: {
        $0 != dependency && package.closure(of: $0).contains(dependency)
      }) {
        lines.append("  \(node(target)) --> \(node(dependency))")
      }
    }
    lines.append("```")
    return lines.joined(separator: "\n")
  }

  /// A Mermaid node id: a target's name with anything but letters and digits dropped.
  static func node(_ target: String) -> String {
    String(
      target.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
  }
}
