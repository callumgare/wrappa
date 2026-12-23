import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// Builds `text`, giving its events and the error it failed with, if it did. With
/// `untilSeen`, its `UNTIL-SEEN` is a shell command that waits until the test has seen that
/// signal trigger (a file it makes then), for at most a minute: a step lasts until a
/// watcher has done its part, however slow a loaded Mac makes it, rather than for a fixed
/// time.
func buildWatching(
  _ text: String, untilSeen signal: String? = nil,
  configure: (inout BuildRequest, URL) throws -> Void = { _, _ in },
  onEvent: @escaping @Sendable (BuildEvent, URL) -> Void = { _, _ in }
) async throws -> (events: [BuildEvent], error: WrappaError?) {
  var (wrappa, request, folder) = try building(text)
  defer { try? FileManager.default.removeItem(at: folder) }
  let seen = folder.appending(path: "seen")
  if signal != nil {
    let wait =
      "i=0; until [ -e '\(seen.path(percentEncoded: false))' ]; do i=$((i+1)); "
      + "if [ $i -gt 1200 ]; then exit 1; fi; sleep 0.05; done"
    try String(contentsOf: request.file, encoding: .utf8)
      .replacingOccurrences(of: "UNTIL-SEEN", with: wait)
      .write(to: request.file, atomically: true, encoding: .utf8)
    request.access.paths.append(folder)
  }
  try configure(&request, folder)
  let build = wrappa.startBuild(request)
  var events: [BuildEvent] = []
  for try await event in build.events {
    if let signal, event.kind == .signalTriggered, event.signal == signal {
      FileManager.default.createFile(atPath: seen.path(percentEncoded: false), contents: nil)
    }
    onEvent(event, folder)
    events.append(event)
  }
  do {
    _ = try await build.result
    return (events, nil)
  } catch let error as WrappaError {
    return (events, error)
  }
}

func triggers(_ events: [BuildEvent], of signal: String) -> [BuildEvent] {
  events.filter { $0.kind == .signalTriggered && $0.signal == signal }
}

private func endedOutcomes(_ events: [BuildEvent]) -> [JSONValue] {
  events.filter { $0.kind == .statementEnded }.map { $0.fields["outcome"] ?? .null }
}

private func buildOutcome(_ events: [BuildEvent]) -> JSONValue? {
  events.last { $0.kind == .buildFinished }?.fields["outcome"]
}

/// The test helper, as `swift test` built it, allowed to be added.
private func helper(_ request: inout BuildRequest) throws -> String {
  let helper = try builtProductsFolder().appending(path: "wrappa-test-helper")
  request.access.paths.append(helper)
  return helper.path(percentEncoded: false)
}

/// What the build's signals do as it runs: what's armed when, what fails the build.
@Suite struct BuildSignalsTests {
  /// @see docs/wrapp/states-and-signals.md § "Signals" - triggers without end, from
  /// one trigger as the build runs, fail the build, naming the signals
  @Test func anOnTriggeringWhatItHearsFailsTheBuild() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL again ON MANUAL TRIGGER
      ON SIGNAL again
        TRIGGER again
      END
      SIGNAL said
        PARAM p --kind=process
        ON LOG "${param.p.output}" CONTAINS "go"
      END
      ON SIGNAL said
        TRIGGER again
      END
      RUN --monitor-process=said echo go
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.code == .stepFailed)
    #expect(failure.summary.contains("without end"))
    #expect(failure.summary.contains("(again)"))
    #expect(triggers(events, of: "again").count <= 50_000)
  }

  /// @see docs/wrapp/states-and-signals.md § "The run order" - with --target, the top
  /// level runs first, without a tree
  /// @see docs/wrapp/states-and-signals.md § "Arming a signal" - a top-level signal
  /// with no parameters is armed for the whole build
  @Test func aTopLevelWatcherIsArmedWithATarget() async throws {
    let written = Flag()
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL said ON LOG "LOGFILE" CONTAINS "hello"
      STAGE game
        RUN UNTIL-SEEN
      END
      LAUNCH /usr/bin/true
      """,
      untilSeen: "said",
      configure: { request, folder in
        let log = folder.appending(path: "said.log")
        try Data().write(to: log)
        let wapFile = try String(contentsOf: request.file, encoding: .utf8)
          .replacingOccurrences(of: "LOGFILE", with: log.path(percentEncoded: false))
        try wapFile.write(to: request.file, atomically: true, encoding: .utf8)
        request.target = "game"
        request.access.paths.append(folder)
      },
      onEvent: { event, folder in
        guard event.kind == .statementReached, event.fields["ends"] == true, !written.isSet
        else { return }
        written.set()
        let handle = try? FileHandle(forWritingTo: folder.appending(path: "said.log"))
        try? handle?.write(contentsOf: Data("hello\n".utf8))
        try? handle?.close()
      })
    #expect(error == nil)
    #expect(triggers(events, of: "said").count == 1)
  }

  /// @see docs/wrapp/states-and-signals.md § "Arming a signal" - --fail-when arms its
  /// signal as --ready-when does, with the process, and a signal with parameters is
  /// disarmed when what armed it ends
  @Test func aStartsFailWhenEndsWithItsProcess() async throws {
    // `seen` watches the same line, armed by the process that writes it: the build moves
    // on only once it's triggered, then gives `broken` as long again, so `broken` had
    // every chance to trigger, had it still been armed, however slow a loaded Mac is.
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      RUN mkdir Resources && touch Resources/log
      SIGNAL broken
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "bad"
      END
      SIGNAL seen
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "bad"
      END
      START --fail-when=broken /usr/bin/true AS quick
      WAIT quick
      START --ready-when=seen echo bad >> Resources/log && sleep 120 AS control
      RUN sleep 0.5
      STOP control
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil, "\(String(describing: error))")
    #expect(triggers(events, of: "seen").count == 1)
  }

  /// @see docs/wrapp/states-and-signals.md § "Arming a signal" - a signal with
  /// parameters may be armed again later, with other arguments
  @Test func aSignalArmedByTwoStartsInTurnFailsTheLater() async throws {
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      RUN mkdir Resources && touch Resources/log
      SIGNAL broken
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "bad"
      END
      START --fail-when=broken /usr/bin/true AS first
      WAIT first
      START --fail-when=broken sleep 120 AS second
      RUN echo bad >> Resources/log && sleep 120
      STOP second
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    // The second START, on line 9.
    #expect(failure.at?.line == 9)
    #expect(failure.summary.contains("broken"))
  }

  /// @see docs/wrapp/processes-and-mounts.md § "Ending a process early" - START
  /// --fail-when fails when the signal triggers, whatever is running then
  /// @see docs/wrapp/states-and-signals.md § "Watching a process" - after the process
  /// exits, wrappa reads each watcher a last time
  @Test func aStartsFailWhenFailsTheBuildWithNoStepRunning() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      ADD --chmod=755 HELPER MacOS/helper
      RUN mkdir Resources && touch Resources/log
      SIGNAL broken
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "stopped-badly"
      END
      START --fail-when=broken MacOS/helper --tag=stopped-badly --on-term=Resources/log --ready=ready sleep 30 AS server
      RUN until [ -e ready ]; do sleep 0.05; done
      LAUNCH /usr/bin/true
      """,
      configure: { request, _ in
        let path = try helper(&request)
        let wapFile = try String(contentsOf: request.file, encoding: .utf8)
          .replacingOccurrences(of: "HELPER", with: path)
        try wapFile.write(to: request.file, atomically: true, encoding: .utf8)
      })
    let failure = try #require(error)
    // The START, on line 8.
    #expect(failure.at?.line == 8)
    #expect(failure.summary.contains("broken"))
    #expect(buildOutcome(events) == "failed")
    #expect(!events.contains { $0.kind == .signingStarted })
  }

  /// @see docs/wrapp/processes-and-mounts.md § "Ending a process early" - RUN
  /// --fail-when fails the step, naming the trigger
  /// @see docs/wrapp/states-and-signals.md § "Watching a process" - after the process
  /// exits, wrappa reads each watcher a last time, so the output written just before it
  /// exited isn't missed
  @Test func aRunsFailWhenFoundInItsLastReadFailsIt() async throws {
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL bad
        PARAM p --kind=process
        ON LOG "${param.p.output}" CONTAINS "bad"
      END
      RUN --fail-when=bad echo bad
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.at?.line == 6)
    #expect(failure.summary.contains("--fail-when signal bad"))
  }

  /// @see docs/wrapp/processes-and-mounts.md § "Ending a process early" - RUN
  /// --done-when lets the step succeed
  @Test func aRunsDoneWhenFoundInItsLastReadLetsItSucceed() async throws {
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL finished
        PARAM p --kind=process
        ON LOG "${param.p.output}" CONTAINS "finished"
      END
      RUN --done-when=finished echo finished && exit 3
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil)
  }

  /// @see docs/wrapp/instructions/start.md § "START" - --ready-when moves on when the signal
  /// is next triggered; given a signal with parameters, it arms it with the process
  @Test func aReadyLineWrittenAsItExitsIsHeard() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL up
        PARAM p --kind=process
        ON LOG "${param.p.output}" CONTAINS "up"
      END
      START --ready-when=up echo up AS quick
      WAIT quick
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil)
    #expect(triggers(events, of: "up").count == 1)
  }

  /// @see docs/wrapp/states-and-signals.md § "Arming a signal" - a signal with no
  /// parameters is one signal: every stage that can see it hears the same triggers, and
  /// isn't given a copy
  @Test func aFileSignalTriggersOnceThroughFrom() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      LAUNCH /usr/bin/true
      STAGE base
        SIGNAL appeared ON FILE "Resources/flag"
        RUN mkdir Resources && touch Resources/flag && UNTIL-SEEN
      END
      STAGE main FROM base
        RUN sleep 0.6
      END
      """,
      untilSeen: "appeared",
      configure: { request, _ in request.target = "main" })
    #expect(error == nil)
    #expect(triggers(events, of: "appeared").count == 1)
  }

  /// @see docs/swift-api.md § "Every start has its finish" - each block still open ends,
  /// innermost first
  @Test func aStageNeedingOneThatFailsHasItsEnd() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      STAGE helper
        RUN exit 1
      END
      RUN mkdir Resources
      ADD stage://helper/x Resources/
      LAUNCH /usr/bin/true
      """)
    #expect(error != nil)
    // RUN mkdir ran; then RUN exit 1, the STAGE helper it's in, and the ADD that needs
    // it, failed.
    #expect(endedOutcomes(events) == ["ran", "failed", "failed", "failed"])
  }
}

/// A flag set once, from any thread.
private final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  func set() { lock.withLock { value = true } }
  var isSet: Bool { lock.withLock { value } }
}
