import Darwin
import Foundation

/// A launch's log, `~/Library/Logs/wrappa/<bundle id>/launch-<time>.log`: the launcher's
/// own lines, each starting `[wrappa] ` and the time, and everything the launch's
/// processes write, as they write it (docs/app-runtime.md § "Logs").
package final class LaunchLog: Sendable {
  /// How many logs an app keeps, this one included.
  package static let kept = 10

  /// The log's file; nil when it couldn't be made, and the launcher's own standard error
  /// takes its place.
  package let file: URL?
  /// Where the launch's processes write: the log, opened to append, so each write lands
  /// whole at its end, or the launcher's standard error without one.
  package let descriptor: Int32

  private init(file: URL?, descriptor: Int32) {
    self.file = file
    self.descriptor = descriptor
  }

  /// Makes this launch's log in `folder`, named for `date`, `-2`, `-3` and so on added if
  /// a log of that second is there already; then removes the oldest beyond the newest
  /// `kept`, this one included.
  package static func open(in folder: URL, at date: Date = Date()) -> LaunchLog {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for attempt in 1...100 {
      let file = folder.appending(path: fileName(for: date, attempt: attempt))
      let descriptor = Darwin.open(
        file.path(percentEncoded: false), O_WRONLY | O_APPEND | O_CREAT | O_EXCL | O_CLOEXEC,
        0o644)
      if descriptor >= 0 {
        prune(folder, keeping: kept)
        return LaunchLog(file: file, descriptor: descriptor)
      }
      guard errno == EEXIST else { break }
    }
    return LaunchLog(file: nil, descriptor: STDERR_FILENO)
  }

  /// `launch-YYYYMMDD-HHMMSS.log`, in local time, `-<n>` before `.log` for the n-th log
  /// started in one second.
  package static func fileName(for date: Date, attempt: Int = 1) -> String {
    let suffix = attempt > 1 ? "-\(attempt)" : ""
    return "launch-\(format(date, "%Y%m%d-%H%M%S"))\(suffix).log"
  }

  /// A line's time: the local date and time, to the millisecond
  /// (`2026-12-10 14:30:05.123`).
  package static func timeText(_ date: Date) -> String {
    let milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded(.down)) % 1000
    return format(date, "%Y-%m-%d %H:%M:%S") + "." + String(format: "%03d", milliseconds)
  }

  /// One of the launcher's own lines: `[wrappa] <time> <text>`.
  package static func lineText(_ text: String, at date: Date) -> String {
    "[wrappa] \(timeText(date)) \(text)\n"
  }

  /// Writes one of the launcher's own lines.
  package func line(_ text: String, at date: Date = Date()) {
    let bytes = Array(Self.lineText(text, at: date).utf8)
    _ = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
  }

  /// Writes a line a process wrote, as written, as a program's output goes to the log
  /// (docs/app-runtime.md § "Logs").
  package func output(_ text: String) {
    let bytes = Array((text + "\n").utf8)
    _ = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
  }

  /// Removes all but the newest `kept` logs in `folder`, newest by when each was last
  /// written, then by name.
  package static func prune(_ folder: URL, keeping kept: Int) {
    let manager = FileManager.default
    let names =
      (try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    let logs = names.filter { $0.hasPrefix("launch-") && $0.hasSuffix(".log") }.map {
      name -> (name: String, modified: Date) in
      let path = folder.appending(path: name).path(percentEncoded: false)
      let modified = (try? manager.attributesOfItem(atPath: path)[.modificationDate]) as? Date
      return (name, modified ?? .distantPast)
    }
    let newestFirst = logs.sorted { ($0.modified, $0.name) > ($1.modified, $1.name) }
    for old in newestFirst.dropFirst(kept) {
      try? manager.removeItem(at: folder.appending(path: old.name))
    }
  }

  private static func format(_ date: Date, _ pattern: String) -> String {
    var seconds = time_t(date.timeIntervalSince1970.rounded(.down))
    var parts = tm()
    localtime_r(&seconds, &parts)
    var buffer = [CChar](repeating: 0, count: 64)
    let count = strftime(&buffer, buffer.count, pattern, &parts)
    return String(decoding: buffer.prefix(count).map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  deinit {
    if file != nil { close(descriptor) }
  }
}

extension LaunchLog {
  /// The line for what a core module's work says the launch waits for, or that it no
  /// longer waits (docs/app-runtime.md § "The error window" - what a launch waits for is
  /// written to the log).
  static func waitingLine(_ text: String?) -> String {
    text.map { "waiting for \($0)" } ?? "no longer waiting"
  }
}
