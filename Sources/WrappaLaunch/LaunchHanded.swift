import Darwin
import Foundation
import WrappaExecutor

/// Programs a command runner's work for a `RUN` in a launch handed to started processes
/// with `belongs-to`, and everything they start: found among the `RUN`'s step's processes
/// (its `WRAPPA_LAUNCH`, its handler's session and children) by each process's lineage,
/// and once the `RUN`'s own has ended (sealed), all that's left of its step, as nothing
/// else of it is left by then
/// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs",
/// docs/internals/sandbox-and-processes.md § "Programs a handler names").
final class LaunchHanded: HandingOwner {
  let step: Int
  private let processes: LaunchProcesses
  private let handler: Locked<pid_t?>
  /// A core module's programs, its roots as a handler's process is.
  private let programs: CoreProgramRoots?
  private let handing: Handing
  /// The started processes holding some of it.
  private let holders = Locked(0)

  /// `handler` is the pid of the step's handler process, once it's started; `programs`,
  /// a core module's work's, served in-process, the programs it started.
  init(
    step: Int, processes: LaunchProcesses, handler: Locked<pid_t?>,
    programs: CoreProgramRoots? = nil
  ) {
    self.step = step
    self.processes = processes
    self.handler = handler
    self.programs = programs
    handing = Handing { sealed in
      let roots = Self.roots(handler, programs)
      return processes.members(
        step: step, roots: roots, exited: sealed ? Set(roots) : programs?.exited ?? [])
    }
  }

  /// A step's, with its handler's pid and its core module's programs, none started yet.
  static func forStep(_ step: Int, _ processes: LaunchProcesses)
    -> (LaunchHanded, Locked<pid_t?>, CoreProgramRoots)
  {
    let (handler, programs) = (Locked<pid_t?>(nil), CoreProgramRoots())
    return (
      LaunchHanded(step: step, processes: processes, handler: handler, programs: programs),
      handler, programs
    )
  }

  private static func roots(_ handler: Locked<pid_t?>, _ programs: CoreProgramRoots?)
    -> [pid_t]
  {
    (handler.get().map { [$0] } ?? []) + (programs?.roots ?? [])
  }

  /// Whether a process is the step's: its handler, or one it started.
  func isStepMember(_ pid: pid_t) -> Bool {
    processes.isMember(
      pid, step: step, roots: Self.roots(handler, programs), exited: programs?.exited ?? [])
  }

  /// A process of the step's, read once and checked to be the step's, so the process kept
  /// is the one checked (docs/internals/sandbox-and-processes.md § "Programs a handler names").
  func member(_ pid: pid_t) -> ProcessRelations? {
    Handing.relations(of: pid) { isStepMember($0) }
  }

  /// Hands programs to the started process `key` names: those of `pids` that aren't the
  /// step's, when any aren't, and none is handed.
  func handOver(_ pids: [pid_t], to key: ObjectIdentifier) -> [pid_t] {
    let named = pids.map { ($0, member($0)) }
    let refused = named.filter { $0.1 == nil }.map(\.0)
    guard refused.isEmpty else { return refused }
    let rest = processes.members(
      step: step, roots: Self.roots(handler, programs), exited: programs?.exited ?? []
    ).filter { !pids.contains($0) }
    return handing.handOver(
      pids, to: key, among: named.compactMap(\.1) + rest.compactMap(ProcessRelations.init))
  }

  /// A started process's share of what's handed over, by the key it was handed with.
  func share(for key: ObjectIdentifier) -> HandedShare {
    HandedShare(key: key, owner: self)
  }

  /// The step's own of `pids`, its processes alive now: those not handed over.
  func own(of pids: [pid_t]) -> [pid_t] {
    handing.own(of: pids)
  }

  /// The step's own has ended: whatever's left of it is the started processes'.
  func seal() {
    handing.seal()
  }

  /// Everything handed over alive now, to any started process: what its handler is
  /// spared when it's ended.
  func handedMembers() -> [pid_t] {
    handing.allHanded()
  }

  func handedMembers(to key: ObjectIdentifier) -> [pid_t] {
    handing.handed(to: key)
  }

  func killHanded(to key: ObjectIdentifier) async -> [pid_t] {
    let end = Date().addingTimeInterval(5)
    repeat {
      LaunchProcesses.signal(handing.handed(to: key), SIGKILL)
      try? await Task.sleep(for: .milliseconds(100))
    } while !handing.handed(to: key).isEmpty && Date() < end
    return handing.handed(to: key)
  }

  func retainHanded() {
    holders.update { $0 += 1 }
  }

  /// Once every started process it was handed to is done, nothing needs looking at.
  func releaseHanded() {
    var last = false
    holders.update {
      $0 -= 1
      last = $0 <= 0
    }
    if last { handing.stopTracking() }
  }
}
