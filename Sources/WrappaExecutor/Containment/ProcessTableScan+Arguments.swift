import Darwin
import Foundation

// Reading the environment a process was started with, for `ProcessTableScan`.
extension ProcessTableScan {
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
