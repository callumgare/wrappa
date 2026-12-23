import Darwin
import Foundation

/// A process as wrappa names it when it signals one it didn't start itself: its pid and
/// when it started, so a pid reused by another process once it has ended is never taken
/// for it (docs/internals/sandbox-and-processes.md § "Programs a handler names").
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
