import Foundation
import WineKit
import WrappaExtensionKit

/// The watchable `WINE::CPU-IDLE [<duration>]`: triggers once Wine's processes, those run
/// from the same Wine as the process it's armed with, have together used under 2% of one
/// core over each second for the whole duration, then counts again
/// (docs/modules/wine/running-programs.md § "Signals").
struct CPUIdle: WrappaWatchable {
  static let keyword = "CPU-IDLE"

  @Argument(name: "duration", kind: .text(.duration)) var duration: String?

  /// Idle is under this share of one core, over a second.
  static let idleShare = 0.02
  static let defaultDuration: TimeInterval = 10

  init() {}

  func watch(_ watching: Watching) async throws {
    let seconds = try duration.map(Self.seconds) ?? Self.defaultDuration
    guard let path = watching.process?["path"]?.stringValue,
      let wine = Self.wineFolder(of: path)
    else {
      throw Refusal(
        "WINE::CPU-IDLE watches Wine's processes, those run from the same Wine as the "
          + "process its signal is given: arm it with a process run by Wine (a signal with a "
          + "process PARAM, given by --monitor-process, --fail-when or --done-when)")
    }
    let processes = WineProcesses(
      wineFolder: wine, prefix: wine.deletingLastPathComponent().appending(path: "wine-prefix"))
    var idleFor: TimeInterval = 0
    var last = processes.cpuTimes()
    while true {
      try await Task.sleep(for: .seconds(1))
      let now = processes.cpuTimes()
      // Counted per process: one that ended takes its time with it, which never hides
      // what the others used.
      let used = WineProcesses.used(from: last, to: now)
      last = now
      idleFor = used < Self.idleShare ? idleFor + 1 : 0
      if idleFor >= seconds {
        try await watching.trigger([:])
        idleFor = 0
      }
    }
  }

  /// The Wine folder (`…/SharedSupport/wine`) a process's program is in, or nil.
  static func wineFolder(of path: String) -> URL? {
    var folder = URL(fileURLWithPath: path).deletingLastPathComponent()
    while folder.path(percentEncoded: false) != "/" {
      if folder.lastPathComponent == "wine",
        folder.deletingLastPathComponent().lastPathComponent == "SharedSupport"
      {
        return folder
      }
      folder = folder.deletingLastPathComponent()
    }
    return nil
  }

  /// A duration in Docker's format (`10s`, `1m30s`), in seconds
  /// (docs/wrapp/types.md § "Text with a meaning").
  static func seconds(_ text: String) throws -> TimeInterval {
    let units: [(String, Double)] = [
      ("ns", 1e-9), ("us", 1e-6), ("µs", 1e-6), ("ms", 1e-3), ("s", 1), ("m", 60), ("h", 3600),
    ]
    var rest = Substring(text)
    var total = 0.0
    while !rest.isEmpty {
      let number = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
      guard let value = Double(number) else { break }
      rest = rest.dropFirst(number.count)
      guard let unit = units.first(where: { rest.hasPrefix($0.0) }) else { break }
      rest = rest.dropFirst(unit.0.count)
      total += value * unit.1
    }
    guard rest.isEmpty, !text.isEmpty else {
      throw Refusal("WINE::CPU-IDLE's \(text) isn't a duration, such as 10s or 1m30s")
    }
    return total
  }
}
