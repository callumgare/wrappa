import Darwin
import Foundation
import Synchronization

/// A program a caller started (``WinePrograms/start(_:options:accessory:)-(String,_,_)``):
/// its process, its output as it comes, and its end.
///
/// Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - a program's output and errors are streamed
public final class WineRun: Sendable {
  /// The program, `bin/wine` running it.
  public let program: any RunningWineProgram
  /// When it started.
  public let started: Date
  /// The file its output is kept in until the run goes away, and its output has been read.
  public let outputFile: URL
  private let cleanExit: WineLaunchOptions.CleanExit?
  private let prefix: URL
  private let buffered: Int
  private let following = Mutex<Following?>(nil)

  /// The stream once it's asked for, and the task that reads the file into it.
  private struct Following: Sendable {
    var stream: AsyncStream<String>
    var task: Task<Void, Never>
  }

  /// How many lines the output stream keeps for a reader that's behind: past these, the
  /// oldest are let go, so a launcher that reads slowly, or not at all, doesn't grow
  /// without end.
  public static let bufferedLines = 4096

  init(
    program: any RunningWineProgram, output: URL, started: Date,
    cleanExit: WineLaunchOptions.CleanExit?, prefix: URL, buffered: Int = WineRun.bufferedLines
  ) {
    self.program = program
    self.outputFile = output
    self.started = started
    self.cleanExit = cleanExit
    self.prefix = prefix
    self.buffered = buffered
  }

  deinit {
    try? FileManager.default.removeItem(at: outputFile)
  }

  /// Its output and errors, line by line, as it writes them: each line without its line
  /// break (a `\r` before it taken off too), and the last given even without one.
  ///
  /// - Following starts on the first access, not when the program starts: a caller that
  ///   never asks for it reads nothing, and one that asks late is given what was written
  ///   from the start, as the file keeps it.
  /// - The stream keeps the newest ``bufferedLines`` lines for a reader that's behind; past
  ///   those the oldest are lost.
  /// - It ends once `bin/wine` has ended and what's in the file then has been read: output
  ///   a program it started writes after that isn't streamed.
  /// - Every access gives the same stream, which has one reader.
  public var output: AsyncStream<String> {
    following.withLock { following in
      if let following { return following.stream }
      let (stream, lines) = AsyncStream<String>.makeStream(
        bufferingPolicy: .bufferingNewest(buffered))
      // The task holds the run, so the file isn't removed while it's read.
      let task = Task.detached { await self.follow(into: lines) }
      following = Following(stream: stream, task: task)
      return stream
    }
  }

  /// Whether its output is being followed, or has been: whether ``output`` was asked for.
  var isFollowing: Bool { following.withLock { $0 != nil } }

  /// Waits until following its output has finished; at once when it never started.
  func followed() async {
    await following.withLock { $0?.task }?.value
  }

  /// Its process id.
  public var processIdentifier: pid_t { program.processIdentifier }

  /// Waits for it to end, with no limit: its exit status, or -1 when it was ended
  /// unseen. Cancelled, it ends the program and returns.
  @discardableResult
  public func wait() async -> Int32 {
    await program.wait(until: .distantFuture) ?? -1
  }

  /// Ends it, `SIGTERM` then `SIGKILL`.
  public func end() async { await program.end() }

  /// Whether a status other than 0 is a clean quit all the same: its `--clean-exit-log`,
  /// written since it started, has its line. False with no `cleanExit`, and for 0.
  public func quitCleanly(status: Int32) -> Bool {
    guard status != 0, let cleanExit else { return false }
    return cleanExit.says(started: started, prefix: prefix)
  }

  /// Whether its output said it found no display (`nodrv_CreateWindow`), which a loaded
  /// Mac can cause: the module runs such a program once more.
  public var foundNoDisplay: Bool {
    let data = FileManager.default.contents(atPath: outputFile.path(percentEncoded: false))
    return data.map { String(decoding: $0, as: UTF8.self).contains(Self.noDisplay) } ?? false
  }

  /// What a program printing it found: no display.
  public static let noDisplay = "nodrv_CreateWindow"

  /// Reads the file as it grows, a line at a time, until the program has ended and what
  /// the file held then is read to its end, or the reader has gone.
  private func follow(into lines: AsyncStream<String>.Continuation) async {
    defer { lines.finish() }
    guard let handle = try? FileHandle(forReadingFrom: outputFile) else { return }
    defer { try? handle.close() }
    var pending = Data()
    while true {
      // Whether it had ended is read before the file, so what it wrote before ending is
      // all in this read.
      let ended = program.exitStatus != nil
      if let chunk = try? handle.readToEnd(), !chunk.isEmpty {
        pending.append(chunk)
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
          let line = Self.line(pending[pending.startIndex..<end])
          pending.removeSubrange(pending.startIndex...end)
          if case .terminated = lines.yield(line) { return }
        }
      }
      if ended {
        if !pending.isEmpty { lines.yield(Self.line(pending)) }
        return
      }
      await pause(.milliseconds(50))
    }
  }

  /// A line's bytes as text, one `\r` at its end taken off.
  static func line(_ bytes: Data) -> String {
    var bytes = bytes
    if bytes.last == UInt8(ascii: "\r") { bytes.removeLast() }
    return String(decoding: bytes, as: UTF8.self)
  }
}
