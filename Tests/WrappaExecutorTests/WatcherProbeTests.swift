import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// A file in a folder of its own, removed when the test ends.
private final class LogFile {
  let folder: URL
  let url: URL

  init(_ contents: [UInt8] = []) throws {
    folder =
      testTemporaryDirectory
      .appending(path: "wrappa-probe-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    url = folder.appending(path: "log")
    try Data(contents).write(to: url)
  }

  func append(_ text: String) throws { try append(Array(text.utf8)) }

  func append(_ bytes: [UInt8]) throws {
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(bytes))
    try handle.close()
  }

  deinit { try? FileManager.default.removeItem(at: folder) }
}

/// `LOG <path> MATCHES` and `CONTAINS`: each line written after it's armed, read in order.
/// @see docs/wrapp/variables-and-signals.md § "Signals" - wrappa reads a LOG in order, so
/// no line is missed
@Suite struct LogProbeTests {
  /// A probe that hands each line it finds back as its data.
  private func everyLine(_ file: URL, fromStart: Bool = false) -> LogProbe {
    LogProbe(file: file, match: .regex("^(?<line>.*)$"), groups: ["line"], fromStart: fromStart)
  }

  @Test func manyLinesInOneReadAreEachFound() throws {
    let log = try LogFile()
    var probe = everyLine(log.url)
    try log.append((1...20_000).map { "line \($0)\n" }.joined())
    let found = probe.read(now: Date(), final: false)
    #expect(found.count == 20_000)
    #expect(found.first?["line"] == .text("line 1"))
    #expect(found.last?["line"] == .text("line 20000"))
  }

  @Test func aLineIsReadOnceEndedAndTheRestAtTheEnd() throws {
    let log = try LogFile()
    var probe = everyLine(log.url)
    try log.append("first\nsec")
    #expect(probe.read(now: Date(), final: false) == [["line": .text("first")]])
    try log.append("ond\nthi")
    #expect(probe.read(now: Date(), final: false) == [["line": .text("second")]])
    try log.append("rd")
    #expect(probe.read(now: Date(), final: true) == [["line": .text("third")]])
  }

  /// A progress bar redraws its line with a carriage return.
  @Test func aCarriageReturnEndsALineAsALineFeedDoes() throws {
    let log = try LogFile()
    var probe = everyLine(log.url)
    try log.append("10%\r20%\r")
    // Whether a line feed follows the last is known only once more is read.
    #expect(probe.read(now: Date(), final: false) == [["line": .text("10%")]])
    try log.append("\ndone\r\n")
    #expect(
      probe.read(now: Date(), final: false) == [
        ["line": .text("20%")], ["line": .text("done")],
      ])
  }

  @Test func aFileWithNoLineBreakIsReadInLinesOfBoundedLength() throws {
    let log = try LogFile()
    var probe = LogProbe(file: log.url, match: .contains("x"))
    try log.append(String(repeating: "x", count: LogProbe.longestLine * 2 + 10))
    #expect(probe.read(now: Date(), final: false).count == 2)
    #expect(probe.read(now: Date(), final: true).count == 1)
  }

  @Test func whatWasThereWhenArmedIsntRead() throws {
    let log = try LogFile(Array("before\n".utf8))
    var probe = everyLine(log.url)
    try log.append("after\n")
    #expect(probe.read(now: Date(), final: false) == [["line": .text("after")]])
  }

  /// @see docs/wrapp/variables-and-signals.md § "Watching a process" - a signal armed
  /// with a process reads its output; it's armed as the process starts, so all of it
  @Test func aProcesssOwnOutputIsReadFromItsStart() throws {
    let log = try LogFile(Array("first\n".utf8))
    var probe = everyLine(log.url, fromStart: true)
    #expect(probe.read(now: Date(), final: false) == [["line": .text("first")]])
  }

  @Test func aUTF16FileIsReadAsText() throws {
    var bytes: [UInt8] = [0xFF, 0xFE]
    for unit in "héllo\r\nworld\n".utf16 { bytes += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
    let log = try LogFile()
    var probe = everyLine(log.url)
    try log.append(bytes)
    #expect(
      probe.read(now: Date(), final: false) == [
        ["line": .text("héllo")], ["line": .text("world")],
      ])
  }

  /// @see docs/wrapp/variables-and-signals.md § "When a signal listens" - a signal with no
  /// parameters is one signal: every stage that can see it hears the same triggers
  @Test func movedToAClonedTreeItCarriesOnFromWhereItWas() throws {
    let old = try LogFile()
    let new = try LogFile()
    var probe = everyLine(old.url)
    try old.append("one\n")
    #expect(probe.read(now: Date(), final: false).count == 1)
    try new.append("one\ntwo\n")
    probe.rebase(from: old.folder, to: new.folder)
    #expect(probe.read(now: Date(), final: false) == [["line": .text("two")]])
  }
}

/// @see docs/wrapp/variables-and-signals.md § "When a signal listens" - a signal with no
/// parameters is one signal, and isn't given a copy
@Suite struct FileProbeTests {
  @Test func aFileSeenInOneTreeIsntSeenAgainInItsClone() throws {
    let old = try LogFile()
    let new = try LogFile()
    var probe = FileProbe(file: old.url, written: "log")
    #expect(probe.read(now: Date(), final: false).count == 1)
    probe.rebase(from: old.folder, to: new.folder)
    #expect(probe.read(now: Date(), final: false).isEmpty)
  }
}
