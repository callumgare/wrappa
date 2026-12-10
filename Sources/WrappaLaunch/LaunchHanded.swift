import Darwin
import Foundation
import WrappaExecutor

/// Programs a command runner's work for a `RUN` in a launch handed to a started process
/// with `belongs-to`, and everything they start: found among the `RUN`'s step's processes
/// (its `WRAPPA_LAUNCH`, its handler's session and children) by their `Lineage`, and once
/// the `RUN` is over, all that's left of its step, as nothing else of it is left by then
/// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs",
/// docs/implementation-notes.md § "Programs a handler names").
final class LaunchHanded: HandedPrograms {
  private struct State {
    var lineage = Lineage()
    var sealed = false
    var tracking: Task<Void, Never>?
  }

  let step: Int
  private let processes: LaunchProcesses
  private let handler: Locked<pid_t?>
  private let state = Locked(State())

  /// `handler` is the pid of the step's handler process, once it's started.
  init(step: Int, processes: LaunchProcesses, handler: Locked<pid_t?>) {
    self.step = step
    self.processes = processes
    self.handler = handler
  }

  /// The step's processes alive now, handed over or not.
  private func stepMembers() -> [pid_t] {
    let roots = handler.get().map { [$0] } ?? []
    let ended = state.get().sealed
    return processes.members(step: step, roots: roots, exited: ended ? Set(roots) : [])
  }

  /// Whether a process is the step's: its handler, or one it started.
  func isStepMember(_ pid: pid_t) -> Bool {
    let roots = handler.get().map { [$0] } ?? []
    return processes.isMember(pid, step: step, roots: roots)
  }

  /// Hands programs over: those of `pids` that aren't the step's, when any aren't, and
  /// none is handed.
  func handOver(_ pids: [pid_t]) -> [pid_t] {
    let refused = pids.filter { !isStepMember($0) }
    guard refused.isEmpty else { return refused }
    let members = (stepMembers() + pids).compactMap(ProcessRelations.init)
    var notFound: [pid_t] = []
    state.update {
      notFound = $0.lineage.add(pids, among: members)
      if $0.tracking == nil && !$0.lineage.isEmpty {
        $0.tracking = Task { [weak self] in
          while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            _ = self.split(self.stepMembers())
          }
        }
      }
    }
    return notFound
  }

  /// The step's own of `pids`, its processes alive now: those not handed over.
  func own(of pids: [pid_t]) -> [pid_t] {
    split(pids).own
  }

  private func split(_ pids: [pid_t]) -> (handed: [pid_t], own: [pid_t]) {
    let found = state.get()
    if found.sealed { return (pids, []) }
    if found.lineage.isEmpty { return ([], pids) }
    let members = pids.compactMap(ProcessRelations.init)
    var result: (handed: [pid_t], own: [pid_t]) = ([], [])
    state.update { result = $0.lineage.split(members) }
    return result
  }

  /// The step is over: whatever's left of it is the started process's.
  func seal() {
    state.update {
      $0.sealed = true
      $0.tracking?.cancel()
      $0.tracking = nil
    }
  }

  var hasHandedOver: Bool { !state.get().lineage.isEmpty }

  func handedMembers() -> [pid_t] {
    hasHandedOver ? split(stepMembers()).handed : []
  }

  func killHanded() async -> [pid_t] {
    let end = Date().addingTimeInterval(5)
    repeat {
      LaunchProcesses.signal(handedMembers(), SIGKILL)
      try? await Task.sleep(for: .milliseconds(100))
    } while !handedMembers().isEmpty && Date() < end
    return handedMembers()
  }

  func retainHanded() {}

  func releaseHanded() {
    state.update {
      $0.tracking?.cancel()
      $0.tracking = nil
    }
  }
}
