import Foundation

/// The root package's targets, as `swift package describe` gives them.
public struct DescribedPackage: Sendable {
  /// Each target's name, and the products it's part of, directly or through
  /// another target.
  public var productMemberships: [String: [String]]
  /// Each target's direct dependencies on other targets.
  public var targetDependencies: [String: [String]]
  /// Each target's source folder, from the package's root.
  public var paths: [String: String]

  /// The root package, described once for every test in the process that asks.
  public static let root = Task { try await describeRoot() }

  /// Describes the root package. It's run with a scratch folder of its own, as the
  /// package's `.build` lock is held by `swift test` while the tests run.
  private static func describeRoot() async throws -> DescribedPackage {
    let scratch = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-describe-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let result = try await runProgram(
      "/usr/bin/env",
      [
        "swift", "package", "--package-path", Repo.root.path(percentEncoded: false),
        "--scratch-path", scratch.path(percentEncoded: false), "describe", "--type", "json",
      ])
    guard result.status == 0 else {
      throw ProgramFailed(
        program: "swift package describe", status: result.status, errorOutput: result.errorOutput)
    }
    // SwiftPM may print notes before the JSON.
    guard let start = result.output.firstIndex(of: "{") else {
      throw ProgramFailed(program: "swift package describe", status: 0, errorOutput: result.output)
    }
    let json = try JSONValue(text: String(result.output[start...]))
    guard case .object(let package) = json, case .array(let targets)? = package["targets"] else {
      throw ProgramFailed(program: "swift package describe", status: 0, errorOutput: "no targets")
    }
    var described = DescribedPackage(productMemberships: [:], targetDependencies: [:], paths: [:])
    for case .object(let target) in targets {
      guard case .string(let name)? = target["name"] else { continue }
      described.productMemberships[name] = strings(target["product_memberships"])
      described.targetDependencies[name] = strings(target["target_dependencies"])
      if case .string(let path)? = target["path"] {
        described.paths[name] = path
      }
    }
    return described
  }

  /// A target and every target it depends on, directly or not.
  public func closure(of target: String) -> Set<String> {
    var seen: Set<String> = []
    var pending = [target]
    while let next = pending.popLast() {
      guard seen.insert(next).inserted else { continue }
      pending += targetDependencies[next] ?? []
    }
    return seen
  }

  private static func strings(_ value: JSONValue?) -> [String] {
    guard case .array(let array)? = value else { return [] }
    return array.compactMap { if case .string(let string) = $0 { string } else { nil } }
  }
}
