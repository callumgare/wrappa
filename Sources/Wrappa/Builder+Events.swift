import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// What a step's work reports as the builder's events: its started processes' lines and
// ends, its downloads, its warnings (docs/formats/events.md § "The builder's events").
extension Builder {
  /// What a process a `START` begins reports: its lines, on the `START`'s run, by its
  /// `AS` name, and its end; nil for anything else.
  func startedEvents(_ planned: PlannedStatement, step: BuildStep) -> StartedProcessEvents? {
    guard planned.keyword == "START" else { return nil }
    let events = self.events
    let name = Self.processName(planned)
    let place = step.place
    return StartedProcessEvents(
      output: { stream, line in
        events.send(
          .output,
          BuildEvent.outputFields(
            run: step.run, process: name, stream: stream.rawValue, line: line))
      },
      ended: { ending in
        events.send(
          .processEnded, Self.processEndedFields(ending, run: step.run, name: name, at: place))
      })
  }

  /// A started process as its events name it: its `AS` name, or, without one, its
  /// command's first word (docs/formats/events.md § "The builder's events" - process-ended).
  static func processName(_ planned: PlannedStatement) -> String {
    if let name = planned.asName { return name }
    let command = planned.arguments.first?.stringValue ?? planned.keyword
    return command.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? command
  }

  /// `process-ended`'s fields: `exited` with status 0, `stopped` by wrappa, `failed` by a
  /// non-zero status or a signal not wrappa's.
  static func processEndedFields(
    _ ending: ProcessEnding, run: Int?, name: String, at place: ErrorPlace
  ) -> [String: JSONValue] {
    var fields: [String: JSONValue] = [
      "run": run.map { .number(Double($0)) } ?? .null, "process": .string(name),
      "duration": .number(ending.duration),
    ]
    if ending.stopped {
      fields["outcome"] = "stopped"
      return fields
    }
    if let signal = ending.signal {
      let signalName = signalNames[signal] ?? "signal \(signal)"
      fields["outcome"] = "failed"
      fields["signal"] = .string(signalName)
      var error = WrappaError(
        code: .stepFailed, summary: "the process \(name) was ended by \(signalName)")
      error.place(place)
      fields["error"] = error.json
    } else if ending.status == 0 {
      fields["outcome"] = "exited"
      fields["exit-code"] = 0
    } else {
      fields["outcome"] = "failed"
      fields["exit-code"] = .number(Double(ending.status))
      var error = WrappaError(
        code: .stepFailed, summary: "the process \(name) exited with status \(ending.status)",
        exitCode: ending.status)
      error.place(place)
      fields["error"] = error.json
    }
    return fields
  }

  /// Signals by their names, as `process-ended` gives one.
  static let signalNames: [Int32: String] = [
    SIGHUP: "SIGHUP", SIGINT: "SIGINT", SIGQUIT: "SIGQUIT", SIGILL: "SIGILL",
    SIGTRAP: "SIGTRAP", SIGABRT: "SIGABRT", SIGBUS: "SIGBUS", SIGFPE: "SIGFPE",
    SIGKILL: "SIGKILL", SIGSEGV: "SIGSEGV", SIGPIPE: "SIGPIPE", SIGALRM: "SIGALRM",
    SIGTERM: "SIGTERM", SIGUSR1: "SIGUSR1", SIGUSR2: "SIGUSR2", SIGXCPU: "SIGXCPU",
    SIGXFSZ: "SIGXFSZ",
  ]

  /// What a step's handler writes, as the step's output.
  func stepOutput(_ step: BuildStep, lines: LastLines, process: String? = nil)
    -> @Sendable (WrappaExecutor.OutputStream, String) -> Void
  {
    let events = self.events
    return { stream, line in
      lines.append(line)
      events.send(
        .output,
        BuildEvent.outputFields(
          run: step.run, process: process, stream: stream.rawValue, line: line))
    }
  }

  /// A step's warnings, as the builder's `warning` events at its line, on its run.
  func warning(at location: SourceLocation, run: Int?) -> @Sendable (String) -> Void {
    let events = self.events
    let statement = run.flatMap { plan.run($0)?.statement }
    return { message in
      events.send(
        .warning,
        BuildEvent.warningFields(message, at: location, statement: statement, run: run))
    }
  }

  /// What downloads a step's URLs, its downloads, waits for their locks and warnings
  /// reported as the builder's events, on its run; nil `held` reports nothing (a download
  /// while the build looks for a layer, which is no run's).
  func makeDownloader(
    access: Access, at: SourceLocation?, run: Int?, held: StepDownloads?,
    to sink: EventSink? = nil
  ) -> Downloader {
    let events = sink ?? self.events
    let providers = wrappa.configuration.downloadProviders.map { provider in
      { @Sendable (checksum: Checksum) async throws -> URL? in
        try await provider.file(for: checksum)
      }
    }
    let runJSON: JSONValue = run.map { .number(Double($0)) } ?? .null
    var downloader = Downloader(
      cache: wrappa.configuration.downloadCache, providers: providers, access: access,
      userAgent: "wrappa/\(Wrappa.version)",
      onProgress: { url, received, total in
        guard held != nil else { return }
        events.send(
          .downloadProgress,
          [
            "run": runJSON, "url": .string(url), "received": .number(Double(received)),
            "total": total.map { .number(Double($0)) } ?? .null,
          ])
      },
      onWarning: { message in
        events.send(.warning, BuildEvent.warningFields(message, at: at, run: run))
      })
    // docs/building/what-builds-keep.md § "The download cache" - a download's lock records its
    // holder, in a store's lock's form.
    if let appID = plan.app.id { downloader.holder = .build(appID, name: plan.app.name) }
    guard let held else { return downloader }
    downloader.onStarted = { url in
      events.send(.downloadStarted, ["run": runJSON, "url": .string(url)])
    }
    downloader.onFinished = { report in held.finished(report) }
    downloader.onLockWaiting = { checksum, holder in
      var fields: [String: JSONValue] = ["run": runJSON, "lock": Self.downloadLockJSON(checksum)]
      if let holder { fields["holder"] = Self.holderJSON(holder) }
      events.send(.lockWaiting, fields)
    }
    downloader.onLockTaken = { checksum in
      events.send(.lockTaken, ["run": runJSON, "lock": Self.downloadLockJSON(checksum)])
    }
    downloader.onLockGivenUp = { checksum, reason in
      events.send(
        .lockGivenUp,
        ["run": runJSON, "lock": Self.downloadLockJSON(checksum), "reason": .string(reason)])
    }
    return downloader
  }
}

/// A step's downloads' finishes: one that succeeded is held until the step says how long
/// unpacking it took, or ends, so its `download-finished` has `unpacked`
/// (docs/formats/events.md § "The builder's events").
final class StepDownloads: @unchecked Sendable {
  private let events: EventSink
  private let run: Int?
  private let lock = NSLock()
  private var held: DownloadReport?

  init(events: EventSink, run: Int?) {
    self.events = events
    self.run = run
  }

  /// A download ended: a success held, anything else sent at once.
  func finished(_ report: DownloadReport) {
    let earlier: DownloadReport? = lock.withLock {
      defer { if report.outcome == .succeeded { held = report } }
      return held
    }
    if let earlier { send(earlier, unpacked: nil) }
    if report.outcome != .succeeded {
      lock.withLock { held = nil }
      send(report, unpacked: nil)
    }
  }

  /// The last download was unpacked, in so many seconds.
  func unpacked(_ seconds: Double) {
    let report: DownloadReport? = lock.withLock {
      defer { held = nil }
      return held
    }
    if let report { send(report, unpacked: seconds) }
  }

  /// What's held, sent as the step ends.
  func flush() {
    let report: DownloadReport? = lock.withLock {
      defer { held = nil }
      return held
    }
    if let report { send(report, unpacked: nil) }
  }

  private func send(_ report: DownloadReport, unpacked: Double?) {
    var fields: [String: JSONValue] = [
      "run": run.map { .number(Double($0)) } ?? .null, "url": .string(report.url),
      "outcome": .string(report.outcome.rawValue), "duration": .number(report.duration),
      "from-cache": .bool(report.fromCache),
    ]
    if let size = report.size { fields["size"] = .number(Double(size)) }
    if let unpacked { fields["unpacked"] = .number(unpacked) }
    if report.outcome == .failed, let error = report.error {
      fields["error"] = Builder.errorJSON(Self.mapped(error))
    }
    events.send(.downloadFinished, fields)
  }

  /// A download's failure as a `WrappaError`, for its event.
  static func mapped(_ error: any Error) -> any Error {
    guard let failed = error as? DownloadFailed else { return error }
    return WrappaError(
      code: .downloadFailed, summary: "\(failed)",
      failures: failed.failures.map { .init(url: $0.url, reason: $0.reason) })
  }
}

extension EventSink {
  /// A sink that keeps what it's sent, as this one's, until `release()` hands it on: for
  /// what a step does before its `statement-reached`, which must come first
  /// (docs/formats/events.md § "Every run is in the plan").
  func holding() -> HeldEvents { HeldEvents(on: self) }
}

/// Events kept for a sink until they can be sent, in the order they came.
final class HeldEvents: @unchecked Sendable {
  private let target: EventSink
  private let lock = NSLock()
  private var kept: [BuildEvent] = []
  private(set) var sink: EventSink!

  init(on target: EventSink) {
    self.target = target
    sink = EventSink(buildID: target.buildID) { [weak self] event in
      self?.lock.withLock { self?.kept.append(event) }
    }
  }

  /// Hands on what's kept.
  func release() {
    let events = lock.withLock {
      defer { kept = [] }
      return kept
    }
    for event in events { target.send(event) }
  }
}
