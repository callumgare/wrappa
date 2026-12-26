import Darwin
import Foundation
import WrappaExtensionKit

/// What a watcher found on one read: each trigger's data, its fields as found (a regex
/// group's text, a file's path, a folder's size, an exit code)
/// (docs/wrapp/states-and-signals.md § "A trigger's data").
package typealias Found = [String: JSONFound]

/// A field's value as a watcher finds it, before its `FIELD` converts it.
package enum JSONFound: Sendable, Hashable {
  case text(String)
  case integer(Int64)
  /// A registered watchable's, checked already against its fields.
  case json(JSONValue)
}

extension Found {
  /// The data as found, for an `ON` with its watcher written in place, which no `FIELD`
  /// converts: a regex group is text.
  package var data: JSONValue {
    .object(
      mapValues { found in
        switch found {
        case .text(let text): .string(text)
        case .integer(let number): .number(Double(number))
        case .json(let value): value
        }
      })
  }
}

/// One of wrappa's own watchables, read each time it's polled: what it found since the
/// last read (docs/wrapp/states-and-signals.md § "Signals"). Each read is quick and
/// bounded: a file's new lines, a folder's size, a process list.
package protocol WatcherProbe: Sendable {
  /// Reads what's new; `final` is the last read, after the process it watches has ended,
  /// which takes a line not yet ended by a newline too.
  mutating func read(now: Date, final: Bool) -> [Found]
  /// The same, each with where in a file it was found, for one that reads a file's lines.
  mutating func readPlaced(now: Date, final: Bool) -> [PlacedFound]
  /// Watches the same path in a tree cloned from the one it watched, keeping what it has
  /// found so far: a signal with no parameters is one signal in every stage built `FROM`
  /// its own (docs/wrapp/states-and-signals.md § "Arming a signal").
  mutating func rebase(from old: URL, to new: URL)
  /// It's disarmed: a registered watchable's watch is sent `unwatch`.
  func disarmed()
  /// Whether a stage built `FROM` the one that armed it carries on with it: a registered
  /// watchable's watch, ended with its stage, doesn't.
  var carriesOn: Bool { get }
}

/// What a watcher found, and where: the line of `file` starting at the byte `position`.
package struct PlacedFound: Sendable {
  package var data: Found
  package var file: String?
  package var position: UInt64 = 0
}

extension WatcherProbe {
  package mutating func readPlaced(now: Date, final: Bool) -> [PlacedFound] {
    read(now: now, final: final).map { PlacedFound(data: $0) }
  }
  package mutating func rebase(from old: URL, to new: URL) {}
  package func disarmed() {}
  package var carriesOn: Bool { true }
}

/// `FILE <path>`: triggers once, when the file is there.
package struct FileProbe: WatcherProbe {
  private(set) var file: URL
  /// The path as the plan writes it, the trigger's `path`.
  let written: String
  private var seen = false

  package init(file: URL, written: String) {
    self.file = file
    self.written = written
  }

  package mutating func rebase(from old: URL, to new: URL) {
    file = Rebasing.path(file, from: old, to: new)
  }

  package mutating func read(now: Date, final: Bool) -> [Found] {
    guard !seen, FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      return []
    }
    seen = true
    return [["path": .text(written)]]
  }
}

/// `GROWS <path>` and `STALLED <path> --for=<duration>`: a folder's size, in bytes, the
/// sizes of the files in it. A folder that takes long to walk (a Wine prefix's
/// thousands of files) is walked less often, so its watcher takes at most about a fifth
/// of the time.
package struct SizeProbe: WatcherProbe {
  private(set) var folder: URL
  /// For `STALLED`: how long its size must stay the same; nil for `GROWS`.
  let stalledFor: Double?
  private var size: Int64
  private var since: Date
  private var fired = false
  private var nextWalk: Date

  package init(folder: URL, stalledFor: Double? = nil, now: Date = Date()) {
    self.folder = folder
    self.stalledFor = stalledFor
    let started = Date()
    size = Self.size(of: folder)
    nextWalk = now.addingTimeInterval(4 * Date().timeIntervalSince(started))
    since = now
  }

  package mutating func rebase(from old: URL, to new: URL) {
    folder = Rebasing.path(folder, from: old, to: new)
  }

  package mutating func read(now: Date, final: Bool) -> [Found] {
    guard final || now >= nextWalk else { return [] }
    let started = Date()
    let current = Self.size(of: folder)
    nextWalk = now.addingTimeInterval(4 * Date().timeIntervalSince(started))
    let changed = current != size
    size = current
    if changed {
      since = now
      fired = false
      return stalledFor == nil ? [["size": .integer(current)]] : []
    }
    guard let stalledFor, !fired, now.timeIntervalSince(since) >= stalledFor else { return [] }
    fired = true
    return [[:]]
  }

  /// The sizes of the files in a folder, all the way down; 0 for one that isn't there.
  package static func size(of folder: URL) -> Int64 {
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
    else { return 0 }
    var total: Int64 = 0
    for case let url as URL in enumerator {
      let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
      if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
    }
    return total
  }
}

/// `PROCESS <process> --start|--end|--window`, of a process wrappa started, or any on the
/// Mac with exactly a name (`--named`).
package struct ProcessProbe: WatcherProbe {
  package enum Target: Sendable {
    case started(MonitoredProcess)
    case named(String)
  }

  package enum Event: String, Sendable {
    case start, end, window
  }

  let target: Target
  let event: Event
  private var running: Set<pid_t>
  private var windowed: Set<pid_t> = []
  private var done = false

  package init(target: Target, event: Event) {
    self.target = target
    self.event = event
    switch target {
    case .started: running = []
    case .named(let name): running = Self.pids(named: name)
    }
    if case .started = target, event == .window { windowed = [] }
  }

  package mutating func read(now: Date, final: Bool) -> [Found] {
    switch target {
    case .started(let process):
      guard !done else { return [] }
      switch event {
      case .start:
        done = true
        return [[:]]
      case .end:
        guard let status = process.exitStatus() else { return [] }
        done = true
        return [["code": .integer(Int64(status))]]
      case .window:
        guard process.exitStatus() == nil, Self.hasWindow(process.pid) else { return [] }
        done = true
        return [[:]]
      }
    case .named(let name):
      let now = Self.pids(named: name)
      defer { running = now }
      switch event {
      case .start:
        return now.subtracting(running).map { _ in [:] }
      case .end:
        return running.subtracting(now).map { _ in [:] }
      case .window:
        var found: [Found] = []
        for pid in now where !windowed.contains(pid) && Self.hasWindow(pid) {
          windowed.insert(pid)
          found.append([:])
        }
        windowed.formIntersection(now)
        return found
      }
    }
  }

  /// The processes on the Mac with exactly this name.
  package static func pids(named name: String) -> Set<pid_t> {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 64)
    let found = pids.withUnsafeMutableBytes { buffer in
      proc_listallpids(buffer.baseAddress, Int32(buffer.count))
    }
    guard found > 0 else { return [] }
    var matching: Set<pid_t> = []
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXCOMLEN) + 1)
    for pid in pids.prefix(Int(found)) where pid > 0 {
      let length = proc_name(pid, &buffer, UInt32(buffer.count))
      guard length > 0 else { continue }
      let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
      if String(decoding: bytes, as: UTF8.self) == name { matching.insert(pid) }
    }
    return matching
  }

  /// Whether a process has a window on screen. The window list gives each window's owner
  /// without screen recording's permission, as no window's name is asked for.
  static func hasWindow(_ pid: pid_t) -> Bool {
    WindowList.owners().contains(pid)
  }
}

/// `EXIT`, in a `WITH`: its statement's process has ended, found on its last read, once
/// all it wrote has been read
/// (docs/wrapp/states-and-signals.md § "Events of a statement's own").
package struct ExitProbe: WatcherProbe {
  let process: MonitoredProcess
  private var done = false

  package init(process: MonitoredProcess) { self.process = process }

  package mutating func read(now: Date, final: Bool) -> [Found] {
    guard final, !done, let status = process.exitStatus() else { return [] }
    done = true
    return [["code": .integer(Int64(status))]]
  }
}

/// A process a step started, for what watches it and reads its fields
/// (docs/wrapp/states-and-signals.md § "Watching a process").
package struct MonitoredProcess: Sendable {
  /// Its `AS` name, for a `START`'s.
  package var name: String?
  package var pid: pid_t
  /// The program's path on this Mac.
  package var path: String
  /// The folder its `stdout`, `stderr` and `output` are written to.
  package var folder: URL
  /// Its exit status, once it has ended.
  package var exitStatus: @Sendable () -> Int32?
  /// Whether it has ended and what it wrote has all been read, so its output files are
  /// whole: what a last read of its watchers waits for.
  package var finished: @Sendable () -> Bool
  /// Whether something else is ending it (a `STOP <name>`, its stage's end, a timeout, a
  /// cancelled build), so its `WITH`'s commands do nothing.
  package var isBeingEnded: @Sendable () -> Bool

  package init(
    name: String?, pid: pid_t, path: String, folder: URL,
    exitStatus: @escaping @Sendable () -> Int32?,
    finished: (@Sendable () -> Bool)? = nil,
    isBeingEnded: @escaping @Sendable () -> Bool = { false }
  ) {
    self.isBeingEnded = isBeingEnded
    self.name = name
    self.pid = pid
    self.path = path
    self.folder = folder
    self.exitStatus = exitStatus
    self.finished = finished ?? { exitStatus() != nil }
  }

  /// Whether a path is one of its own output files, which a watcher armed with it reads
  /// from the start.
  package func isOwnOutput(_ path: String) -> Bool {
    ["stdout", "stderr", "output"].contains { field($0) == path }
  }

  /// A field of it: `path`, `dir`, `name`, `stdout`, `stderr`, `output`; nil for another.
  package func field(_ name: String) -> String? {
    let program = URL(fileURLWithPath: path)
    switch name {
    case "path": return path
    case "dir": return program.deletingLastPathComponent().path(percentEncoded: false)
    case "name": return program.lastPathComponent
    case "stdout", "stderr", "output":
      return folder.appending(path: name).path(percentEncoded: false)
    default: return nil
    }
  }
}

/// How a step whose process a signal can end ended: `--done-when`'s signal, which
/// succeeds, or `--fail-when`'s, which fails it
/// (docs/wrapp/processes-and-mounts.md § "Ending a process early").
package enum StepEnding: Sendable, Hashable {
  case done(String)
  case failed(String)
  /// Its `WITH`'s `STOP`, which succeeds, or its `FAIL`, which fails it for this reason.
  case stoppedByOwn
  case failedByOwn(String)
}

/// A statement its `WITH`'s `FAIL` failed: the reason given, or where the `FAIL` is
/// (docs/wrapp/instructions/fail.md § "FAIL").
package struct FailedByOwn: Error, CustomStringConvertible {
  package var description: String

  package init(_ reason: String) { description = reason }

  /// What a `FAIL` says: its reason, or where it is when it gives none.
  package static func reason(_ given: String?, file: String, line: Int) -> String {
    given ?? "the FAIL at \(file):\(line) failed it"
  }
}

/// A step's process ended by its `--fail-when` signal, which fails the step, naming it.
package struct EndedBySignal: Error, CustomStringConvertible {
  package var signal: String

  package init(signal: String) { self.signal = signal }

  package var description: String {
    "its --fail-when signal \(signal) triggered, so its process was ended"
  }
}

/// What a step's processes tell the build's signals, and wait for from them: a process
/// started (which a watcher may watch, or a value read from), a step's `--fail-when` or
/// `--done-when` signal triggering, a `START`'s `--ready-when`
/// (docs/wrapp/states-and-signals.md § "Arming a signal").
package protocol StepSignals: Sendable {
  /// Whether the step's own process's output is written to files, for a watcher reading
  /// `${param.<name>.output}`.
  var keepsOutput: Bool { get }
  /// The step's process has started: what it arms is armed with it.
  func started(_ process: MonitoredProcess) async
  /// Waits until a signal ends the step's process; nil once cancelled, or when nothing can.
  func ending() async -> StepEnding?
  /// Waits until a `START`'s `--ready-when` signal triggers, or its process ends; true
  /// once it's ready.
  func ready(_ process: MonitoredProcess) async -> Bool
  /// A started process can be ended by its `--fail-when`, or by its `WITH`'s commands: how
  /// to stop it.
  func stoppable(
    _ process: MonitoredProcess, by started: StartedProcess,
    stop: @escaping @Sendable () async -> Void) async
  /// The step's process has ended: its watchers read a last time, and what it armed
  /// disarmed.
  func ended(_ process: MonitoredProcess) async
  /// A process a `START` started has ended, however it ended (by itself, `STOP`, `WAIT`,
  /// its stage's end): its watchers read a last time, then disarmed, and its
  /// `--fail-when` no longer fails the build.
  func processEnded(_ process: MonitoredProcess) async
}
