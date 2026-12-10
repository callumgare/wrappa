import Darwin
import Foundation

/// The processes of a launch, found as best the launcher can, as a launch is unsandboxed
/// (docs/app-runtime.md § "The launch's processes"): what it started, to wait for it at a
/// step's end and to end it when the person quits. Best first:
///
/// - **the responsible pid**, which every process an app opened through LaunchServices
///   starts keeps, however far down; trusted only when the launcher is responsible for
///   itself, and only for the whole launch, not a step; never an XPC service or a system
///   helper, which macOS starts on the launcher's behalf (AppKit's own) as much as on a
///   program's;
/// - **`WRAPPA_LAUNCH`** in its environment (`<launch>:<step>`), which it keeps unless it
///   clears its environment;
/// - **its session**: each program the launch starts is in a session of its own, which
///   its ordinary children stay in;
/// - **its parent chain**, up to a program the launch started that's still running,
///   which a process that's been reparented loses.
///
/// The launcher's other children aren't the launch's: run in a test, the launcher is the
/// test runner, whose children are other tests'.
///
/// See docs/implementation-notes.md § "The launcher's windows" (the responsible pid,
/// agreed) and docs/wrappfile/processes-and-mounts.md § "A `RUN`'s processes" (a fully
/// detached process may be missed).
package struct LaunchProcesses: Sendable {
  /// The variable each process the launch starts is given, naming the launch and its
  /// step (docs/app-runtime.md § "The launch's processes").
  package static let variable = "WRAPPA_LAUNCH"

  /// The launch's id, a new UUID for each launch.
  package let launch: String
  /// The launcher's own pid, never one of the launch's processes.
  package let launcher: pid_t
  /// When the launcher started: a process older than it can't be the launch's.
  let launcherStarted: Double?
  /// The responsible-pid lookup, kept only when it can be trusted.
  package let responsible: ResponsibleProcess?
  /// The buffer a process's environment is read into, kept between calls: it's
  /// `KERN_ARGMAX` bytes, and a window's owner is looked at every 100 ms; with each
  /// process's `WRAPPA_LAUNCH` as it was read, by its pid and start, as the whole table is
  /// read every 250 ms while something's handed over, and again and again as a handler's
  /// session is ended.
  private let arguments = ProcessTableScan.SharedArguments()

  package init(
    launch: String, launcher: pid_t = getpid(),
    responsible: ResponsibleProcess? = ResponsibleProcess.find()
  ) {
    self.launch = launch
    self.launcher = launcher
    launcherStarted = ProcessTableScan.facts(of: launcher)?.started
    self.responsible = responsible.flatMap { $0.isTrusted(for: launcher) ? $0 : nil }
  }

  /// `WRAPPA_LAUNCH`'s value for what a step starts: `<launch>:<step>`, the one program
  /// of a one-program launch being step 1. It's wrappa's own, to be passed on and not
  /// read.
  package func marker(step: Int) -> String { "\(launch):\(step)" }

  /// The launch's processes alive now (`step` nil), or one step's: those `roots` (the
  /// processes the step started itself, each in a session of its own) and what they
  /// started. The launcher is never among them. A root in `exited` has been reaped, so
  /// its pid may be another process's now: only its session is matched, not its pid nor
  /// a child of it (its own children were reparented when it exited), and not its
  /// session either once a live process has its pid (the session's id was reused).
  package func members(step: Int? = nil, roots: [pid_t] = [], exited: Set<pid_t> = [])
    -> [pid_t]
  {
    members(
      step: step, roots: roots, exited: exited,
      in: ProcessTableScan.all(since: launcherStarted, arguments: arguments))
  }

  /// `members`, from a list of processes given rather than read: for tests.
  package func members(
    step: Int?, roots: [pid_t], exited: Set<pid_t> = [], in table: [ProcessFacts]
  ) -> [pid_t] {
    let parents = Dictionary(table.map { ($0.pid, $0.parent) }, uniquingKeysWith: { one, _ in one })
    let alive = Set(table.map(\.pid))
    let test = Membership(
      launch: self, step: step, roots: roots, exited: exited,
      isAlive: { alive.contains($0) }, parent: { parents[$0] })
    return table.compactMap { test.contains($0) ? $0.pid : nil }
  }

  /// Whether one process, alive now, is the launch's (`step` nil) or one step's: as
  /// `members` would find it, reading only that process and its parents rather than the
  /// whole table. For a window's owner, looked at every 100 ms while the loading window
  /// is up (docs/implementation-notes.md § "The launcher's windows").
  package func isMember(
    _ pid: pid_t, step: Int? = nil, roots: [pid_t] = [], exited: Set<pid_t> = []
  ) -> Bool {
    guard var process = ProcessTableScan.facts(of: pid) else { return false }
    if let launcherStarted, let started = process.started, started < launcherStarted {
      return false
    }
    process.marker = arguments.marker(of: pid, started: process.started)
    let test = Membership(
      launch: self, step: step, roots: roots, exited: exited,
      isAlive: { kill($0, 0) == 0 || errno == EPERM },
      parent: { ProcessTableScan.facts(of: $0)?.parent })
    return test.contains(process)
  }

  /// Whether a process is one of `roots`, or was started by one, as its parents say.
  package static func descends(_ pid: pid_t, from roots: Set<pid_t>) -> Bool {
    var current = pid
    for _ in 0..<64 {
      if roots.contains(current) { return true }
      guard let parent = ProcessTableScan.facts(of: current)?.parent, parent > 1 else {
        return false
      }
      current = parent
    }
    return false
  }

  /// When a process started, in seconds since 1970; nil if it isn't alive, or isn't this
  /// account's.
  package static func started(_ pid: pid_t) -> Double? {
    ProcessTableScan.facts(of: pid)?.started
  }

  /// Whether an executable is an XPC service's (`<name>.xpc/Contents/MacOS/<name>`):
  /// launchd starts one on a client's behalf, and macOS holds the client's responsible
  /// process responsible for it. AppKit's own (ViewBridge, the open and save panels,
  /// WebKit's) are started for the launcher, or for a program of the launch, as soon as
  /// either shows a window, and launchd ends them when it sees fit: counted, they'd keep
  /// the launch from ending, and a quit would signal them (the M4 plan's M4b).
  package static func isXPCService(_ executable: String?) -> Bool {
    executable?.contains(".xpc/Contents/MacOS/") ?? false
  }

  /// Whether a process found only by the responsible pid is left out: an XPC service, or
  /// a system helper, whose executable is macOS's own (under `/System/`, but not the data
  /// volume's `/System/Volumes/`, `/usr/libexec/` or `/usr/sbin/`). macOS holds a client
  /// responsible for helpers it starts for it, as `diskimages-helper` is for whoever
  /// attached a disk image; counted, a launch that attaches one would never end, and a
  /// quit would signal it (docs/implementation-notes.md § "The launcher's windows").
  package static func isSystemHelper(_ executable: String?) -> Bool {
    guard let executable else { return false }
    if isXPCService(executable) { return true }
    if executable.hasPrefix("/System/") { return !executable.hasPrefix("/System/Volumes/") }
    return executable.hasPrefix("/usr/libexec/") || executable.hasPrefix("/usr/sbin/")
  }

  /// The tests `members` and `isMember` share, for one process.
  private struct Membership {
    let launch: LaunchProcesses
    let step: Int?
    let sessions: Set<pid_t>
    let running: Set<pid_t>
    let exited: Set<pid_t>
    let isAlive: (pid_t) -> Bool
    let parent: (pid_t) -> pid_t?
    let launchPrefix: String

    init(
      launch: LaunchProcesses, step: Int?, roots: [pid_t], exited: Set<pid_t>,
      isAlive: @escaping (pid_t) -> Bool, parent: @escaping (pid_t) -> pid_t?
    ) {
      self.launch = launch
      self.step = step
      sessions = Set(roots)
      running = sessions.subtracting(exited)
      self.exited = exited
      self.isAlive = isAlive
      self.parent = parent
      launchPrefix = launch.launch + ":"
    }

    func contains(_ process: ProcessFacts) -> Bool {
      guard process.pid != launch.launcher, process.pid > 1 else { return false }
      // An XPC service or system helper macOS started for the launcher (or for a program
      // of the launch) is the launcher's responsibility too, but never the launch's by
      // that alone: by its marker, session or parents, it still is.
      if step == nil, let responsible = launch.responsible,
        responsible.responsible(for: process.pid) == launch.launcher,
        !LaunchProcesses.isSystemHelper(
          process.executable ?? ProcessTableScan.executable(of: process.pid))
      {
        return true
      }
      if let marker = process.marker {
        if step.map({ marker == launch.marker(step: $0) }) ?? marker.hasPrefix(launchPrefix) {
          return true
        }
      }
      if running.contains(process.pid) { return true }
      // An exited root's pid can be reused only once its session is empty (macOS never
      // hands out a pid still used as a session's or group's id), so a live process with
      // that pid means the session id is another's now: neither it nor its session is
      // the launch's.
      if sessions.contains(process.session),
        !(exited.contains(process.session) && isAlive(process.session))
      {
        return true
      }
      // Up its parents, as far as they're known, to a root still running.
      var up = process.parent
      for _ in 0..<64 where up > 1 {
        if running.contains(up) { return true }
        guard let next = parent(up) else { break }
        up = next
      }
      return false
    }
  }

  /// Sends a signal to each.
  package static func signal(_ pids: [pid_t], _ signal: Int32) {
    for pid in pids { kill(pid, signal) }
  }
}

/// What the launcher reads of a process to tell whether it's the launch's.
package struct ProcessFacts: Sendable, Hashable {
  package var pid: pid_t
  package var parent: pid_t
  package var session: pid_t
  /// Its `WRAPPA_LAUNCH`, as it was started with it; nil without one, or when it can't be
  /// read.
  package var marker: String?
  /// When it started, in seconds since 1970.
  var started: Double?
  /// Its executable's path, when it's been read (only a process matched by the
  /// responsible pid alone needs it); nil to read it when it's needed.
  package var executable: String?

  package init(
    pid: pid_t, parent: pid_t, session: pid_t, marker: String?, executable: String? = nil
  ) {
    self.pid = pid
    self.parent = parent
    self.session = session
    self.marker = marker
    self.executable = executable
  }
}

/// Reading the process table: this account's processes, their parents and sessions, and
/// their environments' `WRAPPA_LAUNCH` (`KERN_PROCARGS2`). It's read only when it's
/// needed (at a step's end and a quit), as it costs a little for each process.
enum ProcessTableScan {
  /// The account's processes alive now, but zombies, started no earlier than `since`.
  static func all(since: Double?, arguments: SharedArguments) -> [ProcessFacts] {
    var count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    // Room for processes started since it was counted.
    count += 64
    var pids = [pid_t](repeating: 0, count: Int(count))
    let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    guard found > 0 else { return [] }
    let table: [ProcessFacts] = pids.prefix(Int(found)).compactMap { pid in
      guard var facts = facts(of: pid) else { return nil }
      if let since, let started = facts.started, started < since { return nil }
      facts.marker = arguments.marker(of: pid, started: facts.started)
      return facts
    }
    arguments.forget(allBut: table)
    return table
  }

  /// One process's parent, session and start, if it's alive, this account's and not a
  /// zombie.
  static func facts(of pid: pid_t) -> ProcessFacts? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
      info.pbi_uid == getuid(),
      // SZOMB, from sys/proc.h: ended, waiting to be reaped.
      info.pbi_status != 5
    else { return nil }
    var facts = ProcessFacts(
      pid: pid, parent: pid_t(info.pbi_ppid), session: getsid(pid), marker: nil)
    facts.started = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    return facts
  }

  /// A process's executable's path; nil if it can't be read.
  static func executable(of pid: pid_t) -> String? {
    var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let length = proc_pidpath(pid, &path, UInt32(path.count))
    guard length > 0 else { return nil }
    return String(decoding: path.prefix(Int(length)), as: UTF8.self)
  }

  /// `Arguments`, shared by the calls of a `LaunchProcesses`, one at a time, and each
  /// process's `WRAPPA_LAUNCH` once read: the environment it was started with, read again
  /// only for a process with a pid and start not seen before.
  final class SharedArguments: @unchecked Sendable {
    private struct Seen: Hashable {
      var pid: pid_t
      var started: Double
    }

    private let lock = NSLock()
    private var buffer: Arguments?
    private var markers: [Seen: String?] = [:]

    /// A process's `WRAPPA_LAUNCH`; nil without one.
    func marker(of pid: pid_t, started: Double?) -> String? {
      lock.withLock {
        let seen = started.map { Seen(pid: pid, started: $0) }
        if let seen, let found = markers[seen] { return found }
        if buffer == nil { buffer = Arguments() }
        let read = buffer?.environment(of: pid, named: LaunchProcesses.variable)
        if let seen { markers[seen] = .some(read) }
        return read
      }
    }

    /// Forgets what's been read of processes not in `table`, the whole table alive now.
    func forget(allBut table: [ProcessFacts]) {
      let alive = Set(
        table.compactMap { facts in facts.started.map { Seen(pid: facts.pid, started: $0) } })
      lock.withLock { markers = markers.filter { alive.contains($0.key) } }
    }
  }

  /// A buffer for `KERN_PROCARGS2`, read again for each process.
  struct Arguments {
    private var bytes: [UInt8]

    init() {
      var size = MemoryLayout<Int32>.size
      var maximum: Int32 = 0
      var name: [Int32] = [CTL_KERN, KERN_ARGMAX]
      if sysctl(&name, 2, &maximum, &size, nil, 0) != 0 || maximum <= 0 { maximum = 1 << 20 }
      bytes = [UInt8](repeating: 0, count: Int(maximum))
    }

    /// A variable from the environment the process was started with; nil if it has none
    /// or it can't be read.
    mutating func environment(of pid: pid_t, named variable: String) -> String? {
      var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
      var size = bytes.count
      let read = bytes.withUnsafeMutableBytes { raw in
        sysctl(&name, 3, raw.baseAddress, &size, nil, 0)
      }
      guard read == 0, size > MemoryLayout<Int32>.size else { return nil }
      return Self.variable(variable, in: bytes[..<size])
    }

    /// `KERN_PROCARGS2`'s layout: `argc`, the executable's path, padding, `argc`
    /// arguments, then the environment, each string ending in a 0.
    static func variable(_ variable: String, in bytes: ArraySlice<UInt8>) -> String? {
      guard bytes.count > 4 else { return nil }
      let start = bytes.startIndex
      let count = Int(
        UInt32(bytes[start]) | UInt32(bytes[start + 1]) << 8 | UInt32(bytes[start + 2]) << 16
          | UInt32(bytes[start + 3]) << 24)
      var index = start + 4
      func skipString() {
        while index < bytes.endIndex && bytes[index] != 0 { index += 1 }
      }
      func skipZeros() {
        while index < bytes.endIndex && bytes[index] == 0 { index += 1 }
      }
      skipString()
      skipZeros()
      for _ in 0..<count {
        skipString()
        index += 1
      }
      let prefix = Array((variable + "=").utf8)
      while index < bytes.endIndex && bytes[index] != 0 {
        let begin = index
        skipString()
        let entry = bytes[begin..<index]
        if entry.starts(with: prefix) {
          return String(decoding: entry.dropFirst(prefix.count), as: UTF8.self)
        }
        index += 1
      }
      return nil
    }
  }
}

/// The process macOS holds responsible for another: for every process an app opened
/// through LaunchServices starts, however far down, the app. It's private SPI
/// (`responsibility_get_pid_responsible_for_pid`, in libquarantine, which libSystem
/// loads), found with `dlsym`, so a macOS without it is skipped, with no error
/// (docs/implementation-notes.md § "The launcher's windows").
package struct ResponsibleProcess: Sendable {
  package static let symbol = "responsibility_get_pid_responsible_for_pid"

  private let lookup: @Sendable (pid_t) -> pid_t

  package init(lookup: @escaping @Sendable (pid_t) -> pid_t) {
    self.lookup = lookup
  }

  /// The SPI, if this macOS has it.
  package static func find(symbol: String = symbol) -> ResponsibleProcess? {
    // RTLD_DEFAULT: every image loaded, libSystem's included.
    guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else {
      return nil
    }
    typealias Function = @convention(c) (pid_t) -> pid_t
    let function = unsafeBitCast(address, to: Function.self)
    return ResponsibleProcess { function($0) }
  }

  package func responsible(for pid: pid_t) -> pid_t { lookup(pid) }

  /// Whether a match means anything: only when the launcher is responsible for itself,
  /// as it is when LaunchServices opened it. Run from a terminal or a test, every
  /// process is the terminal's.
  package func isTrusted(for launcher: pid_t) -> Bool { lookup(launcher) == launcher }
}
