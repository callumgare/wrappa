import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What a mount of a registered type needs to be described again where it's removed.
struct MountRemoval {
  var implementation: HandlerImplementation
  var registration: Registration
  var name: String
  var settings: [String: JSONValue]
  var useName: String
}

// A mount of a registered type's removal, described with the context where it happens.
// - docs/extensions/protocol/actions.md § "Mount types" - its removal, asked again
extension Planning {
  /// A mount's type, kept by the id returned for where it's removed: in a build's plan only,
  /// as a launch's context has no `alive` to describe it with. A plain `RUN`'s is never
  /// asked for again.
  mutating func keepRemoval(_ removal: MountRemoval) -> Int? {
    guard !flow.inLaunch, !scope.lint else { return nil }
    processes.nextRemoval += 1
    processes.removals[processes.nextRemoval] = removal
    return processes.nextRemoval
  }

  /// The mounts an `UNMOUNT`, a `STOP` or a `WAIT` removes, described again beside what's
  /// alive where it is: a type that can't be removed there fails the plan at that line.
  mutating func describeUnmounted(at location: SourceLocation) async {
    guard let entry = processes.ended else { return }
    processes.ended = nil
    await describeRemovals(of: entry, at: location)
  }

  /// The mounts still in place at a stage's end, newest first, as wrappa removes them:
  /// each beside what's older, as what's newer has been stopped or removed by then. One
  /// that can't be removed there fails the plan at its `MOUNT` or `RUN --detach`.
  mutating func describeRemovalsAtEnd() async {
    let alive = processes.alive
    defer { processes.alive = alive }
    for (index, entry) in alive.enumerated() where !entry.removals.isEmpty {
      processes.alive = Array(alive[(index + 1)...])
      await describeRemovals(of: entry, at: entry.at, atEnd: true)
    }
  }

  private mutating func describeRemovals(
    of entry: AliveEntry, at location: SourceLocation, atEnd: Bool = false
  ) async {
    let place = atEnd ? " (at its stage's end)" : ""
    for removal in entry.removals.compactMap({ processes.removals.removeValue(forKey: $0) }) {
      _ = await ask(
        removal.implementation, provider: .mountType, action: "describe", phase: .plan,
        name: removal.name,
        properties: [
          "settings": .object(removal.settings),
          "context": .object(runnerContext(removal.registration)),
          "part": "remove",
        ], useName: removal.useName + place, at: location)
    }
  }
}
