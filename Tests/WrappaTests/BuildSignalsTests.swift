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
  /// @see docs/wrapp/variables-and-signals.md § "Signals" - triggers without end, from
  /// one trigger as the build runs, fail the build, naming the signals
  @Test func anOnTriggeringWhatItHearsFailsTheBuild() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL again ON MANUAL TRIGGER
      ON SIGNAL again
        TRIGGER again
      END
      RUN
        echo go
      WITH
        ON OUTPUT CONTAINS "go" THEN TRIGGER again
      END
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.code == .stepFailed)
    #expect(failure.summary.contains("without end"))
    #expect(failure.summary.contains("(again)"))
    #expect(triggers(events, of: "again").count <= 50_000)
  }

  /// @see docs/execution-model.md § "The run order" - with --target, the top
  /// level runs first, without a tree
  /// @see docs/wrapp/variables-and-signals.md § "When a signal listens" - a top-level
  /// signal listens for the whole build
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

  /// @see docs/wrapp/syntax.md § "`WITH`: what's attached to a statement" - its ONs listen
  /// only while the statement's process is alive
  @Test func aStartsOnsEndWithItsProcess() async throws {
    // `control` watches the same line: the build moves on only once it's found, then gives
    // `quick`'s ON as long again, so it had every chance to fail the build, had it still
    // listened, however slow a loaded Mac is.
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      RUN mkdir Resources && touch Resources/log
      RUN --detach AS quick
        /usr/bin/true
      WITH
        ON LOG "Resources/log" CONTAINS "bad" THEN FAIL "it's broken"
      END
      WAIT quick
      RUN --detach AS control
        echo bad >> Resources/log && sleep 120
      WITH
        ON LOG "Resources/log" CONTAINS "bad" THEN READY
      END
      RUN sleep 0.5
      STOP control
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil, "\(String(describing: error))")
  }

  /// @see docs/wrapp/syntax.md § "`WITH`: what's attached to a statement" - the failure is
  /// of the statement it's attached to
  @Test func theLaterOfTwoStartsAlikeFails() async throws {
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      RUN mkdir Resources && touch Resources/log
      RUN --detach AS first
        /usr/bin/true
      WITH
        ON LOG "Resources/log" CONTAINS "bad" THEN FAIL "the first is broken"
      END
      WAIT first
      RUN --detach AS second
        sleep 120
      WITH
        ON LOG "Resources/log" CONTAINS "bad" THEN FAIL "the second is broken"
      END
      RUN echo bad >> Resources/log && sleep 120
      STOP second
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.at?.line == 9)
    #expect(failure.summary.contains("the second is broken"))
  }

  /// @see docs/wrapp/variables-and-signals.md § "Events of a statement's own" - a STOP or a FAIL
  /// does nothing once something else is ending the process, its stage's end here
  @Test func aStartsFailDoesNothingOnceItsStageIsEndingIt() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      ADD --chmod=755 HELPER MacOS/helper
      RUN mkdir Resources && touch Resources/log
      RUN --detach AS server
        MacOS/helper --tag=stopped-badly --on-term=Resources/log --ready=ready sleep 30
      WITH
        ON LOG "Resources/log" CONTAINS "stopped-badly" THEN FAIL "it's broken"
      END
      RUN until [ -e ready ]; do sleep 0.05; done; rm ready
      LAUNCH /usr/bin/true
      """,
      configure: { request, _ in
        let path = try helper(&request)
        let wapFile = try String(contentsOf: request.file, encoding: .utf8)
          .replacingOccurrences(of: "HELPER", with: path)
        try wapFile.write(to: request.file, atomically: true, encoding: .utf8)
      })
    #expect(error == nil, "\(error?.summary ?? "")")
    #expect(buildOutcome(events) == "succeeded")
  }

  /// @see docs/wrapp/processes-and-mounts.md § "Ending a process early" - FAIL
  /// fails the step, with its reason
  /// @see docs/wrapp/variables-and-signals.md § "Watching a process" - after the process
  /// exits, wrappa reads each watcher a last time, so the output written just before it
  /// exited isn't missed
  @Test func aRunsFailFoundInItsLastReadFailsIt() async throws {
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      RUN
        echo bad
      WITH
        ON OUTPUT CONTAINS "bad" THEN FAIL "it said so"
      END
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.at?.line == 2)
    #expect(failure.summary.contains("it said so"))
  }

  /// @see docs/wrapp/processes-and-mounts.md § "Ending a process early" - STOP
  /// lets the step succeed
  @Test func aRunsStopFoundInItsLastReadLetsItSucceed() async throws {
    let (_, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      RUN
        echo finished && exit 3
      WITH
        ON OUTPUT CONTAINS "finished" THEN STOP
      END
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil)
  }

  /// @see docs/wrapp/instructions/run.md § "`RUN --detach`" - with a READY in its
  /// WITH, the build moves on once it's reached
  @Test func aReadyLineWrittenAsItExitsIsHeard() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL up ON MANUAL TRIGGER
      RUN --detach AS quick
        echo up
      WITH
        ON OUTPUT CONTAINS "up"
          TRIGGER up
          READY
        END
      END
      WAIT quick
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil)
    #expect(triggers(events, of: "up").count == 1)
  }

  /// @see docs/wrapp/variables-and-signals.md § "When a signal listens" - it's one signal:
  /// every stage that can see it hears the same triggers, and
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

  /// @see docs/formats/events.md § "Every start has its finish" - each block still open ends,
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
