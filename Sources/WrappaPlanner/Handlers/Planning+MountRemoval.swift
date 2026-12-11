import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What a `MOUNT` of a registered type needs to be described again where it's removed.
struct MountRemoval {
  var implementation: HandlerImplementation
  var registration: Registration
  var name: String
  var settings: [String: JSONValue]
  var useName: String
}

// A mount of a registered type's removal, described with the context where it happens.
// - docs/extensions/extension-protocol.md § "Mount types" - its removal, asked again
extension Planning {
  /// A `MOUNT`'s type, kept for its `UNMOUNT` or its stage's end: in a build's plan only,
  /// as a launch's context has no `alive` to describe it with.
  mutating func keepRemoval(_ removal: MountRemoval) {
    guard !flow.inLaunch, !scope.lint else { return }
    processes.pendingRemoval = removal
  }

  /// The removal kept for the mount being tracked, by its id; nil for none.
  mutating func takePendingRemoval() -> Int? {
    guard let removal = processes.pendingRemoval else { return nil }
    processes.pendingRemoval = nil
    processes.nextRemoval += 1
    processes.removals[processes.nextRemoval] = removal
    return processes.nextRemoval
  }

  /// An `UNMOUNT`'s mount, described again beside what's alive where it is: a type that
  /// can't be removed there fails the plan at the `UNMOUNT`.
  mutating func describeUnmounted(at location: SourceLocation) async {
    guard let entry = processes.unmounted else { return }
    processes.unmounted = nil
    await describeRemoval(of: entry, at: location)
  }

  /// The mounts still in place at a stage's end, newest first, as wrappa removes them:
  /// each beside what's older, as what's newer has been stopped or removed by then. One
  /// that can't be removed there fails the plan at its `MOUNT`.
  mutating func describeRemovalsAtEnd() async {
    let alive = processes.alive
    defer { processes.alive = alive }
    for (index, entry) in alive.enumerated() where entry.removal != nil {
      processes.alive = Array(alive[(index + 1)...])
      await describeRemoval(of: entry, at: entry.at, atEnd: true)
    }
  }

  private mutating func describeRemoval(
    of entry: AliveEntry, at location: SourceLocation, atEnd: Bool = false
  ) async {
    guard let id = entry.removal, let removal = processes.removals.removeValue(forKey: id) else {
      return
    }
    let place = atEnd ? " (at its stage's end)" : ""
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
