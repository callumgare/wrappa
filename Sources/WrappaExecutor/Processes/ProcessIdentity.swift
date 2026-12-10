import Darwin
import Foundation

/// A process as wrappa names it when it signals one it didn't start itself: its pid and
/// when it started, so a pid reused by another process once it has ended is never taken
/// for it (docs/implementation-notes.md § "Programs a handler names").
package struct ProcessIdentity: Sendable, Hashable, CustomStringConvertible {
  package let pid: pid_t
  /// When it started, in microseconds since 1970.
  package let started: UInt64

  /// The process alive now with this pid; nil when none is, or it has ended and waits to
  /// be reaped.
  package init?(_ pid: pid_t) {
    guard let relations = ProcessRelations(pid) else { return nil }
    self = relations.identity
  }

  init(pid: pid_t, started: UInt64) {
    self.pid = pid
    self.started = started
  }

  /// Whether it's still alive: a process with its pid that started when it did.
  package var isAlive: Bool { ProcessRelations(pid)?.identity == self }

  /// Sends it a signal, only while it's still the process it was.
  package func signal(_ signal: Int32) {
    if isAlive { Darwin.kill(pid, signal) }
  }

  package var description: String { "\(pid)" }
}

/// A process's place among others: who it is, its parent, its process group and its
/// session.
package struct ProcessRelations: Sendable, Hashable {
  package let identity: ProcessIdentity
  package let parent: pid_t
  package let group: pid_t
  package let session: pid_t

  /// What's known of a process alive now; nil when none has the pid, or it has ended.
  package init?(_ pid: pid_t) {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    // SZOMB, from sys/proc.h: ended, waiting to be reaped.
    guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
      info.pbi_status != 5
    else { return nil }
    identity = ProcessIdentity(
      pid: pid, started: UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec))
    parent = pid_t(info.pbi_ppid)
    group = pid_t(info.pbi_pgid)
    session = getsid(pid)
  }

  init(identity: ProcessIdentity, parent: pid_t, group: pid_t, session: pid_t) {
    (self.identity, self.parent, self.group, self.session) = (identity, parent, group, session)
  }
}

/// Programs a command runner's work for a `RUN` handed to a started process with
/// `belongs-to`, and everything they start, before and after: told apart from the rest of
/// the `RUN`'s step by their parents, and by a process group or session of their own
/// (one no other of the step's processes was in when they were handed over), so a child
/// that outlives its parent is still found. Each time it's asked, what it finds is
/// remembered, so a child seen once stays found though its parent ends
/// (docs/implementation-notes.md § "Programs a handler names").
package struct Lineage: Sendable {
  private var known: Set<ProcessIdentity> = []
  private var groups: Set<pid_t> = []
  private var sessions: Set<pid_t> = []

  package init() {}

  package var isEmpty: Bool { known.isEmpty }

  /// Adds the programs handed over, among `members`, every process of the step's alive
  /// now: those of `pids` that aren't among them, when any aren't, and none is added.
  package mutating func add(_ pids: [pid_t], among members: [ProcessRelations]) -> [pid_t] {
    let byPid = Dictionary(members.map { ($0.identity.pid, $0) }) { one, _ in one }
    let refused = pids.filter { byPid[$0] == nil }
    guard refused.isEmpty else { return refused }
    let handed = pids.compactMap { byPid[$0] }
    known.formUnion(handed.map(\.identity))
    // What's handed already, so a group or session it shares with them isn't counted as
    // the step's own.
    let found = split(members).handed
    let others = members.filter { !found.contains($0.identity.pid) }
    for program in handed {
      if !others.contains(where: { $0.group == program.group }) { groups.insert(program.group) }
      if !others.contains(where: { $0.session == program.session }) {
        sessions.insert(program.session)
      }
    }
    return refused
  }

  /// Splits the step's processes alive now into those handed over, with what they
  /// started, and the step's own; what's found handed is remembered.
  package mutating func split(_ members: [ProcessRelations]) -> (handed: [pid_t], own: [pid_t]) {
    guard !known.isEmpty else { return ([], members.map(\.identity.pid)) }
    var handed = Set(members.filter { known.contains($0.identity) }.map(\.identity.pid))
    var grew = true
    while grew {
      grew = false
      for member in members where !handed.contains(member.identity.pid) {
        if handed.contains(member.parent) || groups.contains(member.group)
          || sessions.contains(member.session)
        {
          handed.insert(member.identity.pid)
          grew = true
        }
      }
    }
    let alive = Set(members.map(\.identity))
    known = known.filter { alive.contains($0) || $0.isAlive }
    known.formUnion(members.filter { handed.contains($0.identity.pid) }.map(\.identity))
    return (
      members.map(\.identity.pid).filter { handed.contains($0) },
      members.map(\.identity.pid).filter { !handed.contains($0) }
    )
  }
}

/// Programs handed to a started process, from another step, which it ends when it's
/// stopped: what's alive of them now, and letting go of them once they've all ended
/// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
package protocol HandedPrograms: AnyObject, Sendable {
  /// Those alive now, with everything they started.
  func handedMembers() -> [pid_t]
  /// Kills those alive, so none starts another meanwhile: what's still alive after.
  func killHanded() async -> [pid_t]
  /// A started process holds on to them until it calls `releaseHanded()`.
  func retainHanded()
  /// The started process is done with them.
  func releaseHanded()
}
