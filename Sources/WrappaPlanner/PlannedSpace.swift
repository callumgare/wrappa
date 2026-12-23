import Foundation
import WrappaExtensionKit

/// The disk space a build needs at least: each volume and what it's for, and the steps
/// whose writes couldn't be counted (docs/building/planning.md § "The space it needs").
public struct PlannedSpace: Sendable, Hashable {
  public var volumes: [Volume]
  /// The steps not counted, by their number in the run order (from 1), `ON BUILD END`'s
  /// steps numbered on from its last.
  public var unknown: [Int]
  /// A plan read back from its JSON: its `unknown` steps as the JSON has them.
  package var unknownRead: [JSONValue]?

  public init(volumes: [Volume], unknown: [Int]) {
    self.volumes = volumes
    self.unknown = unknown
  }

  /// A volume, by its name and where it's mounted (two can share a name), what it's for,
  /// and the bytes it needs at least.
  public struct Volume: Sendable, Hashable {
    public var name: String
    public var path: String
    /// `build`, where the tree is built (the layers' volume), or `staging`, where the app
    /// is staged, beside its destination, when that's another volume.
    public var purpose: String
    public var atLeast: Int64

    public init(name: String, path: String, purpose: String, atLeast: Int64) {
      self.name = name
      self.path = path
      self.purpose = purpose
      self.atLeast = atLeast
    }

    var json: JSONValue {
      [
        "volume": .string(name), "path": .string(path), "for": .string(purpose),
        "at-least": .number(Double(atLeast)),
      ]
    }
  }

  /// As `wrappa plan` prints it last: `needs at least 2.4 GB on Macintosh HD, and 6.1 GB
  /// on Games, and what 3 steps write`.
  var text: String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .decimal
    var parts = volumes.filter { $0.atLeast > 0 }.map {
      "\(formatter.string(fromByteCount: $0.atLeast)) on \($0.name)"
    }
    // A plan read back counts the steps its JSON lists.
    let count = unknownRead?.count ?? unknown.count
    if count > 0 {
      parts.append("what \(count) step\(count == 1 ? " writes" : "s write")")
    }
    guard !parts.isEmpty else { return "needs no space for steps" }
    return "needs at least " + parts.joined(separator: ", and ")
  }
}

extension Plan {
  /// The plan's `space` in JSON: each volume, and the steps whose writes are unknown
  /// (docs/building/planning.md § "The space it needs").
  var spaceJSON: JSONValue {
    var unknown: [JSONValue] = []
    let uncounted = space.map { Set($0.unknown) }
    for (offset, run) in stepsToRun.enumerated() {
      // Without an estimate, every step's writes are unknown.
      if let uncounted, !uncounted.contains(offset + 1) { continue }
      unknown.append([
        "run": run.step.run.map { .number(Double($0)) } ?? .null,
        "stage": run.stage.map(JSONValue.string) ?? .null,
        "keyword": .string(run.step.keyword),
      ])
    }
    return [
      "volumes": .array((space?.volumes ?? []).map(\.json)),
      "unknown": .array(space?.unknownRead ?? unknown),
    ]
  }

  /// The plan text's last line: what the build needs.
  var spaceText: String {
    if let text = space?.text { return text }
    let count = stepsToRun.count
    return count == 0
      ? "needs no space for steps"
      : "needs at least what \(count) step\(count == 1 ? " writes" : "s write")"
  }
}
