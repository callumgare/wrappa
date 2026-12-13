import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// A build's events, and how it ended: its app, or the error it failed with.
private func run(
  _ text: String, configure: (inout BuildRequest, URL) throws -> Void = { _, _ in },
  onEvent: @escaping @Sendable (BuildEvent, URL) -> Void = { _, _ in }
) async throws -> (events: [BuildEvent], error: WrappaError?) {
  var (wrappa, request, folder) = try building(text)
  defer { try? FileManager.default.removeItem(at: folder) }
  try configure(&request, folder)
  let build = wrappa.startBuild(request)
  var events: [BuildEvent] = []
  for try await event in build.events {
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

private func triggers(_ events: [BuildEvent], of signal: String) -> [BuildEvent] {
  events.filter { $0.kind == .trigger && $0.signal == signal }
}

private func stageEnds(_ events: [BuildEvent]) -> [JSONValue] {
  events.filter { $0.kind == .stageFinished }.map {
    ["stage": $0.fields["stage"] ?? .null, "outcome": $0.fields["outcome"] ?? .null]
  }
}

/// The test helper, as `swift test` built it, allowed to be added.
private func helper(_ request: inout BuildRequest) throws -> String {
  let helper = try builtProductsFolder().appending(path: "wrappa-test-helper")
  request.access.paths.append(helper)
  return helper.path(percentEncoded: false)
}

/// What the build's signals do as it runs: what's armed when, what fails the build.
@Suite struct BuildSignalsTests {
  /// @see docs/wrappfile/states-and-signals.md § "Signals" - triggers without end, from
  /// one trigger as the build runs, fail the build, naming the signals
  @Test func anOnTriggeringWhatItHearsFailsTheBuild() async throws {
    let (events, error) = try await run(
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

  /// @see docs/wrappfile/states-and-signals.md § "The run order" - with --target, the top
  /// level runs first, without a tree
  /// @see docs/wrappfile/states-and-signals.md § "Arming a signal" - a top-level signal
  /// with no parameters is armed for the whole build
  @Test func aTopLevelWatcherIsArmedWithATarget() async throws {
    let written = Flag()
    let (events, error) = try await run(
      """
      APP --default-id=com.example.events
      SIGNAL said ON LOG "LOGFILE" CONTAINS "hello"
      STAGE game
        RUN sleep 3
      END
      LAUNCH /usr/bin/true
      """,
      configure: { request, folder in
        let log = folder.appending(path: "said.log")
        try Data().write(to: log)
        let wrappfile = try String(contentsOf: request.wrappfile, encoding: .utf8)
          .replacingOccurrences(of: "LOGFILE", with: log.path(percentEncoded: false))
        try wrappfile.write(to: request.wrappfile, atomically: true, encoding: .utf8)
        request.target = "game"
        request.access.paths.append(folder)
      },
      onEvent: { event, folder in
        guard event.kind == .statementStarted, event.statement?.isStep == true, !written.isSet
        else { return }
        written.set()
        let handle = try? FileHandle(forWritingTo: folder.appending(path: "said.log"))
        try? handle?.write(contentsOf: Data("hello\n".utf8))
        try? handle?.close()
      })
    #expect(error == nil)
    #expect(triggers(events, of: "said").count == 1)
  }

  /// @see docs/wrappfile/states-and-signals.md § "Arming a signal" - --fail-when arms its
  /// signal as --ready-when does, with the process, and a signal with parameters is
  /// disarmed when what armed it ends
  @Test func aStartsFailWhenEndsWithItsProcess() async throws {
    let (_, error) = try await run(
      """
      APP --default-id=com.example.events
      RUN mkdir Resources && touch Resources/log
      SIGNAL broken
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "bad"
      END
      START --fail-when=broken /usr/bin/true AS quick
      WAIT quick
      RUN echo bad >> Resources/log && sleep 1
      LAUNCH /usr/bin/true
      """)
    #expect(error == nil)
  }

  /// @see docs/wrappfile/states-and-signals.md § "Arming a signal" - a signal with
  /// parameters may be armed again later, with other arguments
  @Test func aSignalArmedByTwoStartsInTurnFailsTheLater() async throws {
    let (_, error) = try await run(
      """
      APP --default-id=com.example.events
      RUN mkdir Resources && touch Resources/log
      SIGNAL broken
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "bad"
      END
      START --fail-when=broken /usr/bin/true AS first
      WAIT first
      START --fail-when=broken sleep 30 AS second
      RUN echo bad >> Resources/log && sleep 2
      STOP second
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.statement?.number == 4)
    #expect(failure.statement?.keyword == "START")
    #expect(failure.summary.contains("broken"))
  }

  /// @see docs/wrappfile/processes-and-mounts.md § "Ending a process early" - START
  /// --fail-when fails when the signal triggers, whatever is running then
  /// @see docs/wrappfile/states-and-signals.md § "Watching a process" - after the process
  /// exits, wrappa reads each watcher a last time
  @Test func aStartsFailWhenFailsTheBuildWithNoStepRunning() async throws {
    let (events, error) = try await run(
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
        let wrappfile = try String(contentsOf: request.wrappfile, encoding: .utf8)
          .replacingOccurrences(of: "HELPER", with: path)
        try wrappfile.write(to: request.wrappfile, atomically: true, encoding: .utf8)
      })
    let failure = try #require(error)
    #expect(failure.statement?.keyword == "START")
    #expect(failure.summary.contains("broken"))
    #expect(stageEnds(events) == [["stage": nil, "outcome": "failed"]])
    #expect(!events.contains { $0.kind == .signingStarted })
  }

  /// @see docs/wrappfile/processes-and-mounts.md § "Ending a process early" - RUN
  /// --fail-when fails the step, naming the trigger
  /// @see docs/wrappfile/states-and-signals.md § "Watching a process" - after the process
  /// exits, wrappa reads each watcher a last time, so the output written just before it
  /// exited isn't missed
  @Test func aRunsFailWhenFoundInItsLastReadFailsIt() async throws {
    let (_, error) = try await run(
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
    #expect(failure.statement?.number == 1)
    #expect(failure.summary.contains("--fail-when signal bad"))
  }

  /// @see docs/wrappfile/processes-and-mounts.md § "Ending a process early" - RUN
  /// --done-when lets the step succeed
  @Test func aRunsDoneWhenFoundInItsLastReadLetsItSucceed() async throws {
    let (_, error) = try await run(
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

  /// @see docs/wrappfile/instructions.md § "START" - --ready-when moves on when the signal
  /// is next triggered; given a signal with parameters, it arms it with the process
  @Test func aReadyLineWrittenAsItExitsIsHeard() async throws {
    let (events, error) = try await run(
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

  /// @see docs/wrappfile/states-and-signals.md § "Arming a signal" - a signal with no
  /// parameters is one signal: every stage that can see it hears the same triggers, and
  /// isn't given a copy
  @Test func aFileSignalTriggersOnceThroughFrom() async throws {
    let (events, error) = try await run(
      """
      APP --default-id=com.example.events
      LAUNCH /usr/bin/true
      STAGE base
        SIGNAL appeared ON FILE "Resources/flag"
        RUN mkdir Resources && touch Resources/flag && sleep 0.6
      END
      STAGE main FROM base
        RUN sleep 0.6
      END
      """,
      configure: { request, _ in request.target = "main" })
    #expect(error == nil)
    #expect(triggers(events, of: "appeared").count == 1)
  }

  /// @see docs/wrappfile/states-and-signals.md § "The builder's events" - stage-finished:
  /// failed
  @Test func aStageNeedingOneThatFailsHasItsEnd() async throws {
    let (events, error) = try await run(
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
    #expect(
      stageEnds(events) == [
        ["stage": "helper", "outcome": "failed"], ["stage": nil, "outcome": "failed"],
      ])
  }
}

/// A watcher's data checked against its signal's, as a `TRIGGER`'s is when planned.
/// @see docs/wrappfile/states-and-signals.md § "Declaring a signal" - a regex group is
/// text, converted by its FIELD, or an error naming the line when it isn't one
@Suite struct TriggerDataTests {
  struct Case: Sendable, CustomTestStringConvertible {
    var field: String
    var line: String
    var regex = #"n=(?<n>\S*)"#
    var fails: [String]

    var testDescription: String { "\(field) given \(line)" }
  }

  static let cases: [Case] = [
    Case(field: "--kind=number", line: "n=5", fails: []),
    Case(field: "--kind=number", line: "n=abc", fails: [#""abc""#, "Wrappfile:4"]),
    Case(field: "--kind=number", line: "n=nan", fails: [#""nan""#]),
    Case(field: "--kind=number", line: "n=1e999", fails: [#""1e999""#]),
    Case(field: "--kind=integer", line: "n=1.5", fails: ["integer"]),
    Case(field: "--kind=bool", line: "n=yes", fails: ["true or false"]),
    Case(field: "--kind=text --one-of=a,b", line: "n=c", fails: ["one of"]),
    Case(
      field: "--kind=number", line: "n=x", regex: #"n=(?<n>\d+)?x"#,
      fails: ["expected a field n"]),
  ]

  @Test(arguments: cases)
  func aWatchersDataIsCheckedAgainstItsFields(_ given: Case) async throws {
    let (events, error) = try await run(
      """
      APP --default-id=com.example.events
      SIGNAL found
        PARAM p --kind=process
        ON LOG "${param.p.output}" MATCHES "\(given.regex)"
        FIELD n \(given.field)
      END
      RUN --monitor-process=found echo "\(given.line)"
      LAUNCH /usr/bin/true
      """)
    if given.fails.isEmpty {
      #expect(error == nil)
      #expect(triggers(events, of: "found").count == 1)
      return
    }
    let failure = try #require(error)
    for text in given.fails { #expect(failure.summary.contains(text), "\(failure.summary)") }
    #expect(triggers(events, of: "found").isEmpty)
  }

  /// @see docs/wrappfile/instructions.md § "TRIGGER" - its data is checked against its
  /// FIELDs' kinds
  @Test func anOnsTriggerIsCheckedAgainstItsFields() async throws {
    let (events, error) = try await run(
      """
      APP --default-id=com.example.events
      SIGNAL found
        PARAM p --kind=process
        ON LOG "${param.p.output}" MATCHES "(?<word>\\S+)"
      END
      SIGNAL progress
        ON MANUAL TRIGGER
        FIELD percent --kind=number
      END
      ON SIGNAL found
        TRIGGER progress --percent=${signal.found.word}
      END
      RUN --monitor-process=found echo abc
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.summary.contains("Wrappfile:10"), "\(failure.summary)")
    #expect(failure.summary.contains("percent"), "\(failure.summary)")
    #expect(triggers(events, of: "progress").isEmpty)
  }

  /// A value that isn't one (a number JSON can't hold) never turns all that holds it, an
  /// event, into `null`.
  @Test func aNumberJSONCantHoldIsWrittenAsNull() {
    #expect(JSONValue.object(["a": .number(.nan), "b": 1]).jsonText == #"{"a":null,"b":1}"#)
  }
}

/// A flag set once, from any thread.
private final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  func set() { lock.withLock { value = true } }
  var isSet: Bool { lock.withLock { value } }
}

/// @see docs/building/planning.md § "Its schema" - a trigger's `at`, with `via`, the custom
/// instructions it was expanded from
@Suite struct PlannedTriggerTests {
  @Test func aTriggerInACustomInstructionSaysWhereItWasExpandedFrom() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=com.example.events
      SIGNAL phase
        ON MANUAL TRIGGER
        FIELD name --kind=text
      END
      REGISTER INSTRUCTION announce
        TRIGGER phase --name=announced
        RUN /usr/bin/true
      END
      ANNOUNCE
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: flow.folder) }
    let plan = try #require(try await flow.plan().plan)
    let trigger = try #require(plan.signals.first { $0.name == "phase" }?.triggers?.first)
    let run = try #require(plan.steps.first { $0.keyword == "RUN" })
    #expect(!run.via.isEmpty)
    #expect(trigger.via == run.via)
  }
}
