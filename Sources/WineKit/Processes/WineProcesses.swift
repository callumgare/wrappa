import Darwin
import Foundation

/// One of Wine's processes in a prefix, as the Mac's process list shows it.
public struct WineProcess: Sendable, Hashable {
  /// Its process id.
  public var pid: pid_t
  /// Its executable's real path, in the version's own files.
  public var executable: String
  /// Its working folder's real path; empty when it can't be read.
  public var workingFolder: String
  /// Its Windows name, lower-cased: the last part of its first argument
  /// (`C:\windows\system32\services.exe` is `services.exe`).
  public var name: String
}

/// Wine's processes in a prefix, found from the Mac's process list, never by asking the
/// server, so they're found when the server has gone.
///
/// docs/modules/wine.md § "Sharing a Wine server" - Wine's processes in the prefix
public struct WineProcesses: Sendable {
  /// The folder the version's own files are in (`SharedSupport/wine`), real.
  public var wineFolder: String
  /// The prefix's folder and the folder it's in, real. Not used to find Wine's
  /// processes: one app has one prefix, and its programs work anywhere.
  public var prefix: String
  /// The folder the prefix is in, real.
  public var prefixParent: String

  /// Wine's own system programs, which serve the server rather than a person.
  public static let systemPrograms: Set<String> = [
    "wineserver", "services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe",
    "rpcss.exe", "explorer.exe", "lsass.exe",
  ]

  /// The processes of the Wine in `wineFolder`, for the prefix at `prefix`; both paths are
  /// made real.
  public init(wineFolder: URL, prefix: URL) {
    self.wineFolder = Self.real(wineFolder)
    let prefixPath = Self.real(prefix)
    self.prefix = prefixPath
    self.prefixParent = (prefixPath as NSString).deletingLastPathComponent
  }

  /// The processes of an installation's Wine, in its prefix.
  public init(_ installation: WineInstallation) {
    self.init(wineFolder: installation.wine, prefix: installation.prefix)
  }

  /// Wine's processes now: run from this app's own Wine (its executable in the version's
  /// own files, by real path, so never another app's), wherever they work, as a program
  /// on a drive works through the `app` link or under `/Volumes`. One app has one prefix,
  /// so they're the prefix's.
  public func list() -> [WineProcess] {
    let mine = getpid()
    var found: [WineProcess] = []
    var arguments = ProcessArguments()
    for pid in Self.allPIDs() where pid > 0 && pid != mine {
      guard let executable = Self.executable(of: pid), Self.isAtOrUnder(executable, wineFolder)
      else { continue }
      let first = arguments.first(of: pid) ?? executable
      found.append(
        WineProcess(
          pid: pid, executable: executable, workingFolder: Self.workingFolder(of: pid) ?? "",
          name: Self.windowsName(first)))
    }
    return found
  }

  /// Wine's processes now whose Windows name is `name` (`game.exe`, or a path ending in
  /// it), matched without case.
  ///
  /// Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - Windows processes found by their
  /// exe's name
  public func named(_ name: String) -> [WineProcess] {
    let wanted = Self.windowsName(name)
    return list().filter { $0.name == wanted }
  }

  /// Whether one of Wine's processes is its server: named `wineserver`, by its first
  /// argument or its executable.
  public static func isServer(_ process: WineProcess) -> Bool {
    process.name == "wineserver"
      || (process.executable as NSString).lastPathComponent == "wineserver"
  }

  /// Whether only system programs, and the leftovers named, are left (none at all
  /// counts).
  public static func onlySystemPrograms(_ processes: [WineProcess], leftovers: Set<String> = [])
    -> Bool
  {
    let ignored = systemPrograms.union(leftovers.map { $0.lowercased() })
    return processes.allSatisfy { ignored.contains($0.name) }
  }

  /// Kills each with `SIGKILL`.
  public static func kill(_ processes: [WineProcess]) {
    for process in processes { _ = Darwin.kill(process.pid, SIGKILL) }
  }

  /// The CPU time Wine's processes in the prefix have used between them, in seconds:
  /// two readings a while apart tell how busy Wine was.
  public func cpuTime() -> TimeInterval {
    list().reduce(0) { $0 + (Self.cpuTime(of: $1.pid) ?? 0) }
  }

  /// Each of Wine's processes' CPU time so far, by pid.
  public func cpuTimes() -> [pid_t: TimeInterval] {
    var times: [pid_t: TimeInterval] = [:]
    for process in list() { times[process.pid] = Self.cpuTime(of: process.pid) }
    return times
  }

  /// The CPU time used between two readings of `cpuTimes`: each process still there, what
  /// it used since; one new, all it used; one that ended, nothing, so its going never
  /// hides what the others used.
  public static func used(
    from before: [pid_t: TimeInterval], to after: [pid_t: TimeInterval]
  ) -> TimeInterval {
    after.reduce(0) { total, entry in total + max(entry.value - (before[entry.key] ?? 0), 0) }
  }

  /// A process's CPU time so far, user and system, in seconds.
  public static func cpuTime(of pid: pid_t) -> TimeInterval? {
    var info = proc_taskinfo()
    let size = Int32(MemoryLayout<proc_taskinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    let ticks = Double(info.pti_total_user + info.pti_total_system)
    return ticks * Double(base.numer) / Double(base.denom) / 1_000_000_000
  }

  /// A Windows program's name from its first argument, lower-cased.
  static func windowsName(_ argument: String) -> String {
    let last = argument.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last
    return (last.map(String.init) ?? argument).lowercased()
  }

  static func isAtOrUnder(_ path: String, _ folder: String) -> Bool {
    path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
  }

  static func real(_ url: URL) -> String {
    let path = url.path(percentEncoded: false)
    guard let resolved = realpath(path, nil) else {
      return url.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/")
    }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  static func allPIDs() -> [pid_t] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 64)
    let found = pids.withUnsafeMutableBytes { buffer in
      proc_listallpids(buffer.baseAddress, Int32(buffer.count))
    }
    guard found > 0 else { return [] }
    return Array(pids.prefix(Int(found)))
  }

  static func executable(of pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    guard length > 0 else { return nil }
    return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  static func workingFolder(of pid: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
    return path.isEmpty ? nil : path
  }
}

/// A buffer for `KERN_PROCARGS2`, read for each process: `argc`, the executable's path,
/// padding, then the arguments, each string ending in a 0.
struct ProcessArguments {
  private var bytes: [UInt8]

  init() {
    var size = MemoryLayout<Int32>.size
    var maximum: Int32 = 0
    var name: [Int32] = [CTL_KERN, KERN_ARGMAX]
    if sysctl(&name, 2, &maximum, &size, nil, 0) != 0 || maximum <= 0 { maximum = 1 << 20 }
    bytes = [UInt8](repeating: 0, count: Int(maximum))
  }

  /// The process's first argument; nil if it can't be read.
  mutating func first(of pid: pid_t) -> String? {
    var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = bytes.count
    let read = bytes.withUnsafeMutableBytes { raw in
      sysctl(&name, 3, raw.baseAddress, &size, nil, 0)
    }
    guard read == 0, size > MemoryLayout<Int32>.size else { return nil }
    return Self.first(in: bytes[..<size])
  }

  static func first(in bytes: ArraySlice<UInt8>) -> String? {
    var index = bytes.startIndex + 4
    while index < bytes.endIndex && bytes[index] != 0 { index += 1 }
    while index < bytes.endIndex && bytes[index] == 0 { index += 1 }
    let start = index
    while index < bytes.endIndex && bytes[index] != 0 { index += 1 }
    guard start < index else { return nil }
    return String(decoding: bytes[start..<index], as: UTF8.self)
  }
}
