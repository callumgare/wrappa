import Foundation
import Testing
import WrappaExtensionKit
import WrappaSyntax

@testable import Wrappa

/// A Wrappfile built in a folder of its own, its watchers looked at often.
func building(_ text: String) throws -> (Wrappa, BuildRequest, URL) {
  let folder = try temporaryFolder("events")
  try text.write(to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
  var configuration = Configuration(
    caches: .isolated(at: folder.appending(path: "caches")),
    resourceFolder: try builtProductsFolder())
  configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
  configuration.watchInterval = 0.25
  configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
  var request = BuildRequest(wrappfile: folder.appending(path: "Wrappfile"))
  request.destination = .init(folder.appending(path: "Out/Built.app", directoryHint: .isDirectory))
  return (try Wrappa(configuration: configuration), request, folder)
}

/// @see docs/swift-api.md § "Building"
@Suite struct StartedBuildTests {
  @Test func itsEventsComeInOrderAndItsResultIsTheApp() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      RUN echo hello
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let build = wrappa.startBuild(request)
    var kinds: [String] = []
    for try await event in build.events { kinds.append(event.kind.rawValue) }
    let app = try await build.result
    #expect(app.url?.lastPathComponent == "Built.app")
    #expect(kinds.first == "build-started")
    #expect(kinds.last == "build-finished")
    #expect(kinds.contains("output"))
    #expect(build.startedFirstStep)
  }

  /// @see docs/swift-api.md § "Building" - a typed view of one signal decodes each
  /// trigger's data
  @Test func triggersOfOneSignalAreDecoded() async throws {
    struct Phase: Decodable, Sendable, Equatable { var name: String }
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      SIGNAL phase
        ON MANUAL TRIGGER
        FIELD name --kind=text
      END
      SIGNAL other ON MANUAL TRIGGER
      TRIGGER phase --name=installing
      TRIGGER other
      RUN /usr/bin/true
      TRIGGER phase --name=done
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let build = wrappa.startBuild(request)
    var phases: [Phase] = []
    for try await phase in build.events.triggers(of: "phase", as: Phase.self) {
      phases.append(phase)
    }
    _ = try await build.result
    #expect(phases == [Phase(name: "installing"), Phase(name: "done")])
  }

  /// @see docs/swift-api.md § "Building" - `request.outputEvents = false` leaves output out
  @Test func outputEventsCanBeLeftOut() async throws {
    var (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      RUN echo hello
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    request.outputEvents = false
    let build = wrappa.startBuild(request)
    var kinds: [String] = []
    for try await event in build.events { kinds.append(event.kind.rawValue) }
    _ = try await build.result
    #expect(!kinds.contains("output"))
    #expect(kinds.contains("step-finished"))
    _ = wrappa
  }

  /// @see docs/swift-api.md § "Building" - `build.cancel()` is the only way to cancel a
  /// started build, which throws `CancellationError`
  /// @see docs/wrappfile/states-and-signals.md § "The builder's events" - stage-finished's
  /// outcome is cancelled
  @Test func cancellingEndsTheBuild() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      RUN sleep 30
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let build = wrappa.startBuild(request)
    var outcome: JSONValue?
    var stageOutcome: JSONValue?
    for try await event in build.events {
      if event.kind == .stepStarted { build.cancel() }
      if event.kind == .buildFinished { outcome = event.fields["outcome"] }
      if event.kind == .stageFinished { stageOutcome = event.fields["outcome"] }
    }
    await #expect(throws: CancellationError.self) { try await build.result }
    #expect(outcome == "cancelled")
    #expect(stageOutcome == "cancelled")
    #expect(build.startedFirstStep)
  }
}

/// @see docs/swift-api.md § "Building" - every event but `output` is kept until it's read;
/// output is kept up to the newest lines, older ones dropped with an event saying how many
@Suite struct EventBufferTests {
  private func event(_ kind: BuildEvent.Kind, _ fields: [String: JSONValue] = [:]) -> BuildEvent {
    BuildEvent(kind: kind, build: "b", time: Date(), fields: fields)
  }

  private func output(_ line: String, from source: JSONValue = ["process": "p"]) -> BuildEvent {
    event(.output, ["source": source, "stream": "stdout", "line": .string(line)])
  }

  private func drain(_ buffer: EventBuffer) async -> [BuildEvent] {
    buffer.finish()
    var events: [BuildEvent] = []
    while let event = await buffer.next() { events.append(event) }
    return events
  }

  @Test func theOldestOutputIsDroppedAndCounted() async {
    let buffer = EventBuffer(limit: 3)
    buffer.append(event(.buildStarted))
    for index in 1...5 { buffer.append(output("line \(index)")) }
    buffer.append(event(.buildFinished))
    let events = await drain(buffer)
    #expect(
      events.map(\.kind) == [
        .buildStarted, .outputDropped, .output, .output, .output, .buildFinished,
      ])
    #expect(events[1].fields["count"] == 2)
    #expect(events[1].fields["source"] == ["process": "p"])
    #expect(events[2...4].map { $0.fields["line"] } == ["line 3", "line 4", "line 5"])
  }

  @Test func eachSourceHasItsOwnCount() async {
    let buffer = EventBuffer(limit: 2)
    buffer.append(output("a1", from: ["process": "a"]))
    buffer.append(output("b1", from: ["process": "b"]))
    buffer.append(output("a2", from: ["process": "a"]))
    buffer.append(output("b2", from: ["process": "b"]))
    let events = await drain(buffer)
    #expect(events.map(\.kind) == [.outputDropped, .outputDropped, .output, .output])
    #expect(events[0].fields["source"] == ["process": "a"])
    #expect(events[1].fields["source"] == ["process": "b"])
  }

  /// Once its `output-dropped` event has been read, a source's next dropped line has one
  /// of its own, where that line was.
  @Test func aDropAfterItsCountWasReadIsCountedAnew() async {
    let buffer = EventBuffer(limit: 2)
    for index in 1...3 { buffer.append(output("a\(index)")) }
    let first = await buffer.next()
    #expect(first?.kind == .outputDropped)
    #expect(first?.fields["count"] == 1)
    buffer.append(output("a4"))
    let events = await drain(buffer)
    #expect(events.map(\.kind) == [.outputDropped, .output, .output])
    #expect(events[0].fields["count"] == 1)
    #expect(events[1...].map { $0.fields["line"] } == ["a3", "a4"])
  }

  @Test func manyLinesOverTheLimitAreCountedInOneEvent() async {
    let buffer = EventBuffer(limit: 100)
    buffer.append(event(.stepStarted))
    for index in 1...200_000 { buffer.append(output("line \(index)")) }
    buffer.append(event(.stepFinished))
    let events = await drain(buffer)
    #expect(events.count == 103)
    #expect(events[1].kind == .outputDropped)
    #expect(events[1].fields["count"] == 199_900)
    #expect(events[2].fields["line"] == "line 199901")
    #expect(events.last?.kind == .stepFinished)
  }

  @Test func otherEventsAreNeverDropped() async {
    let buffer = EventBuffer(limit: 1)
    for index in 1...20 { buffer.append(event(.stepStarted, ["n": .number(Double(index))])) }
    let events = await drain(buffer)
    #expect(events.count == 20)
  }
}

/// @see docs/execution-model.md § "When a value is known" - a value known only when reached
/// is worked out as the build runs, with the operators planning uses
@Suite struct ReachedValuesTests {
  private let at = SourceLocation(file: "Wrappfile", line: 1, column: 1)

  private func evaluate(_ tagged: JSONValue, _ reads: [String: JSONValue] = [:]) throws
    -> JSONValue
  {
    try ReachedValues.evaluate(tagged, at: at) { reads[$0] }
  }

  @Test func operatorsWorkAsPlanningsDo() throws {
    let percent: JSONValue = [
      "op": "/",
      "args": [
        ["op": "*", "args": [["read": "signal.copying.done"], ["value": 100]]],
        ["read": "signal.copying.total"],
      ],
    ]
    #expect(
      try evaluate(percent, ["signal.copying.done": 1, "signal.copying.total": 4]) == 25)
    #expect(try evaluate(["op": "NOT", "args": [["value": false]]]) == true)
    #expect(try evaluate(["op": "-", "args": [["value": 3]]]) == -3)
    #expect(try evaluate(["op": ">", "args": [["read": "x"], ["value": 1]]], ["x": 2]) == true)
  }

  @Test func textAndIndexesAreWorkedOut() throws {
    let text: JSONValue = ["text": ["exited ", ["read": "signal.ended.code"]]]
    #expect(try evaluate(text, ["signal.ended.code": 3]) == "exited 3")
    let index: JSONValue = ["index": ["read": "state.list"], "key": ["value": 1]]
    #expect(try evaluate(index, ["state.list": ["a", "b"]]) == "b")
  }

  @Test func aReadWithNoValueIsAProblem() {
    #expect(throws: Problem.self) { try evaluate(["read": "signal.missing"]) }
  }

  @Test func aWrongOperandIsTheProblemPlanningGives() {
    #expect {
      try evaluate(["op": "+", "args": [["value": 1], ["value": "a"]]])
    } throws: { error in
      (error as? Problem)?.check == "wrong-operand"
    }
  }
}
