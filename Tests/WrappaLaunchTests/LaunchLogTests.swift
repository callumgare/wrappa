import Foundation
import Testing
import WrappaTestSupport

@testable import WrappaLaunch

/// A date in local time.
func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int)
  -> Date
{
  var components = DateComponents()
  (components.year, components.month, components.day) = (year, month, day)
  (components.hour, components.minute, components.second) = (hour, minute, second)
  return Calendar.current.date(from: components)!
}

/// A temporary folder of a test's own.
func testFolder(_ name: String) throws -> URL {
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

/// @see docs/app-runtime.md § "Logs"
@Suite struct LaunchLogTests {
  /// `<time>` is when it started, in local time, `YYYYMMDD-HHMMSS`.
  @Test func itsNamedForWhenItStartedInLocalTime() {
    let date = localDate(2026, 12, 10, 14, 30, 5)
    #expect(LaunchLog.fileName(for: date) == "launch-20261210-143005.log")
  }

  /// `-2`, `-3` and so on are added for a second launch that starts within the same
  /// second.
  @Test func aSecondLaunchInTheSameSecondGetsASuffix() throws {
    let folder = try testFolder("log-suffix")
    defer { try? FileManager.default.removeItem(at: folder) }
    let date = localDate(2026, 12, 10, 14, 30, 5)
    let names = (1...3).map { _ in LaunchLog.open(in: folder, at: date).file?.lastPathComponent }
    #expect(
      names == [
        "launch-20261210-143005.log", "launch-20261210-143005-2.log",
        "launch-20261210-143005-3.log",
      ])
  }

  /// Each of the launcher's own lines starts `[wrappa] ` and the time.
  @Test func theLaunchersLinesStartWithWrappaAndTheTime() {
    let date = localDate(2026, 12, 10, 14, 30, 5).addingTimeInterval(0.042)
    #expect(
      LaunchLog.lineText("quit (SIGTERM)", at: date)
        == "[wrappa] 2026-12-10 14:30:05.042 quit (SIGTERM)\n")
  }

  @Test func linesAreAppendedToTheFile() throws {
    let folder = try testFolder("log-lines")
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = LaunchLog.open(in: folder)
    log.line("one")
    log.line("two")
    let file = try #require(log.file)
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines.allSatisfy { $0.hasPrefix("[wrappa] ") })
    #expect(lines.last?.hasSuffix(" two") == true)
  }

  /// The newest 10 are kept, this one included: by when each was last written, then by
  /// name, and only the launch's own logs.
  @Test func theNewestTenAreKept() throws {
    let folder = try testFolder("log-prune")
    defer { try? FileManager.default.removeItem(at: folder) }
    let manager = FileManager.default
    for index in 1...12 {
      let file = folder.appending(path: String(format: "launch-20200101-0000%02d.log", index))
      try Data().write(to: file)
      try manager.setAttributes(
        [.modificationDate: Date().addingTimeInterval(Double(index - 100))],
        ofItemAtPath: file.path(percentEncoded: false))
    }
    try Data().write(to: folder.appending(path: "notes.txt"))
    LaunchLog.prune(folder, keeping: 10)
    let left = try manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
    #expect(left.count == 11)
    #expect(left.contains("notes.txt"))
    #expect(!left.contains("launch-20200101-000001.log"))
    #expect(!left.contains("launch-20200101-000002.log"))
  }
}
