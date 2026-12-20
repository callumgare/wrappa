import ArgumentParser
import Foundation
import Wrappa

/// `wrappa replay <events.jsonl>`, hidden: draws a recorded `--reporter json` log as a
/// reporter would have, at the events' own times, or writes it as an asciicast recording
/// (docs/implementation-notes.md § "`wrappa replay`"). For a bug report's log, the golden
/// tests and the website.
struct Replay: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "Draws a recorded --reporter json log as a reporter would.",
    shouldDisplay: false)

  @Argument(help: "The log: wrappa build --reporter json's stderr, one event a line.")
  var events: String
  @Option(help: "How to draw it: auto, pretty, plain, json or none.")
  var reporter: Reporter = .auto
  @Flag(name: .shortAndLong, help: "Shows more of the build: -v or -vv.")
  var verbose: Int
  @Option(help: "The terminal's width, over its own (a cast's: 100 when not on a terminal).")
  var width: Int?
  @Option(help: "The terminal's height, over its own (a cast's: 30 when not on a terminal).")
  var height: Int?
  @Option(help: "How many times faster than the build it's drawn.")
  var speed: Double = 1
  @Option(help: "Write an asciicast v2 recording of pretty's drawing to this file instead.")
  var cast: String?

  func validate() throws {
    guard speed > 0 else { throw ValidationError("--speed is more than 0, not \(speed)") }
    if let width, width < 20 { throw ValidationError("--width is at least 20, not \(width)") }
    if let height, height < 2 { throw ValidationError("--height is at least 2, not \(height)") }
    if cast != nil, reporter != .auto, reporter != .pretty {
      throw ValidationError("--cast records pretty: it can't be given --reporter \(reporter)")
    }
  }

  func execute() async throws {
    let log = try readEvents()
    let terminal = ReporterOutput.terminalSize(STDERR_FILENO)
    if let cast {
      let settings = ReporterSettings(.pretty, verbosity: verbose)
      let recording = Cast.record(
        log, settings: settings, width: width ?? terminal?.width ?? 100,
        height: height ?? terminal?.height ?? 30)
      try Data(recording.utf8).write(to: absolute(cast))
      return
    }
    let settings = ReporterSettings(reporter, verbosity: verbose)
    let clock = ReplayClock(start: log.lazy.compactMap(Self.time).first, speed: speed)
    let reporter: any BuildReporter =
      settings.reporter == .pretty
      ? PrettyReporter(
        settings: settings, output: .standardError, clock: { clock.now }, width: width,
        height: height)
      : makeBuildReporter(settings)
    let exitAfter = Self.exitAfter
    // docs/cli.md § "Stopping a build" - a signal stops it. The reporter ends inside the
    // work, while the signals' handlers are still there, so a second Ctrl-C while it ends
    // finds them, and the terminal is left as it was.
    do {
      try await Interrupts.cancelling {
        do {
          for (index, event) in log.enumerated() {
            if let time = Self.time(event) { try await clock.sleep(until: time) }
            reporter.event(event)
            if index + 1 == exitAfter { Self.exitWithoutEnding(reporter) }
          }
        } catch {
          await reporter.finish()
          throw error
        }
        await reporter.finish()
      }
    } catch let interrupted as Interrupted {
      throw ExitCode(ExitCodes.interrupted(by: interrupted.signal))
    }
  }

  /// In a debug build, `WRAPPA_TEST_REPLAY_EXIT_AFTER=<n>` has the replay call `exit` after
  /// its nth event, with the reporter not ended: for testing that the cursor's shown again
  /// on `exit`.
  static var exitAfter: Int? {
    #if DEBUG
      ProcessInfo.processInfo.environment["WRAPPA_TEST_REPLAY_EXIT_AFTER"].flatMap { Int($0) }
    #else
      nil
    #endif
  }

  private static func exitWithoutEnding(_ reporter: any BuildReporter) -> Never {
    (reporter as? PrettyReporter)?.draw()
    Darwin.exit(3)
  }

  /// The log's events, a JSON object a line; blank lines skipped.
  func readEvents() throws -> [JSONValue] {
    let path = absolute(events).path(percentEncoded: false)
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
      throw ValidationError("can't read \(events)")
    }
    var log: [JSONValue] = []
    for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    where !line.trimmingCharacters(in: .whitespaces).isEmpty {
      guard let event = try? JSONValue(json: String(line)), event["kind"] != nil else {
        throw ValidationError("\(events):\(number + 1) isn't one of the builder's events")
      }
      log.append(event)
    }
    return log
  }

  static func time(_ event: JSONValue) -> Date? {
    BuildTable.date(event["time"]?.stringValue)
  }
}

/// A recorded build's time, played back from when the replay started, `speed` times faster.
struct ReplayClock: Sendable {
  private let start: Date
  private let began = ContinuousClock.now
  private let speed: Double

  init(start: Date?, speed: Double) {
    self.start = start ?? Date()
    self.speed = speed
  }

  /// The build's time now.
  var now: Date {
    let elapsed = ContinuousClock.now - began
    let seconds =
      Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    return start.addingTimeInterval(seconds * speed)
  }

  /// Sleeps until the build's time is `time`.
  func sleep(until time: Date) async throws {
    let seconds = time.timeIntervalSince(now) / speed
    if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) }
  }
}
