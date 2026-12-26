import Darwin
import Foundation
import WrappaExtensionKit

/// What a core module's work served in-process is given at launch alone: what the
/// launch's log says it waits for, what it closes at the launch's end, and the
/// programs it starts, told to the launch as they start and end.
package struct CoreLaunchHooks: Sendable {
  package var waitingFor: (@Sendable (String?) async -> Void)?
  package var launchEnd: CoreLaunchEnd?
  package var programs: CoreProgramRoots?
  /// What shows a program's windows as the app's own: the launcher's.
  package var windowHost: (any LaunchWindowHost)?

  package init(
    waitingFor: (@Sendable (String?) async -> Void)? = nil, launchEnd: CoreLaunchEnd? = nil,
    programs: CoreProgramRoots? = nil, windowHost: (any LaunchWindowHost)? = nil
  ) {
    self.waitingFor = waitingFor
    self.launchEnd = launchEnd
    self.programs = programs
    self.windowHost = windowHost
  }
}

/// The programs a core module's work started, each in a session of its own: the roots of
/// its step's processes, as a program handler's pid is its. A launch can't always find
/// them by their `WRAPPA_LAUNCH`, as macOS shows no other process the environment of one
/// of its own programs (`/bin/sh`, a script's), so they're told to it as they start
/// (docs/app-runtime.md § "The launch's processes").
package final class CoreProgramRoots: @unchecked Sendable {
  private let lock = NSLock()
  private var started: [pid_t] = []
  private var ended: Set<pid_t> = []

  package init() {}

  /// The programs started, running or not.
  package var roots: [pid_t] { lock.withLock { started } }
  /// Those of them that have ended and been reaped: their pids may be another's now.
  package var exited: Set<pid_t> { lock.withLock { ended } }

  package func add(_ pid: pid_t) { lock.withLock { started.append(pid) } }
  package func end(_ pid: pid_t) { _ = lock.withLock { ended.insert(pid) } }
}
