import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A `MOUNT` in a `RUN`'s `WITH`, planned: what it mounts, as its `RUN` keeps it, and its
/// type's handling, for one of a registered type.
struct WithMount {
  var option: InstructionUse.GivenOption
  var typed: PlannedHandling?
  var at: SourceLocation
}

// The `MOUNT`s of a `RUN`'s `WITH`, in place while its command runs
// (docs/wrapp/instructions/mount.md § "MOUNT").
extension Planning {
  /// Each `MOUNT` of a `WITH`, worked out where it's written; nil when one fails, which is
  /// reported.
  mutating func withMountUses(_ node: BoundStatement) async -> [WithMount]? {
    var mounts: [WithMount] = []
    for mount in Self.withMounts(of: node) {
      let run = beginRun(of: mount)
      recorder.reached.append(run)
      defer {
        recorder.reached.removeLast()
        endRun(run)
      }
      guard let use = await use(of: mount),
        let typed = await planTypeMounts("MOUNT", mount, of: node.syntax.keyword.uppercased())
      else { return nil }
      mounts.append(
        WithMount(
          option: .init(name: "mount", value: use.use.mount), typed: typed.first?.handling,
          at: mount.syntax.location))
    }
    return mounts
  }
}
