import Foundation
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// A failure as fixtures' `error.json` states it.
func errorJSON(_ error: Error) -> WrappaTestSupport.JSONValue {
  guard let error = error as? WrappaError else {
    return .object(["code": .string("not-a-wrappa-error"), "message": .string("\(error)")])
  }
  var statement: WrappaTestSupport.JSONValue = .null
  if let failed = error.statement, let json = try? testJSON(failed.json) { statement = json }
  return .object([
    "code": .string(error.code.rawValue),
    // The statement that failed, for a build: its keyword and its line.
    "statement": statement,
    "failures": .array(
      error.failures.map { .object(["url": .string($0.url), "reason": .string($0.reason)]) }),
    "problems": .array(
      error.problems.map { problem in
        var at: [String: WrappaTestSupport.JSONValue] = [:]
        if let location = problem.location {
          at = [
            "file": .string(location.file), "line": .number(Double(location.line)),
            "column": .number(Double(location.column)),
          ]
        }
        return .object([
          "check": .string(problem.check), "message": .string(problem.message),
          "at": .object(at),
        ])
      }),
  ])
}

/// An error as `error.json` describes it: a subset of `errorJSON`, and with
/// `message-contains`, each text found in its message or one of its problems', and
/// `message-lacks`, each text found in none of them.
func expectError(_ error: Error, as expected: WrappaTestSupport.JSONValue) {
  var expected = expected
  var texts: [String] = []
  var lacks: [String] = []
  if case .object(var object) = expected {
    if case .array(let wanted)? = object.removeValue(forKey: "message-contains") {
      texts = wanted.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    if case .array(let unwanted)? = object.removeValue(forKey: "message-lacks") {
      lacks = unwanted.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    expected = .object(object)
  }
  let actual = errorJSON(error)
  let difference = JSONSubset.difference(expected: expected, actual: actual)
  #expect(difference == nil, "\(difference!)\nerror: \(actual)")
  let messages =
    [(error as? WrappaError)?.summary ?? "\(error)"]
    + ((error as? WrappaError)?.problems.map(\.message) ?? [])
  for text in texts {
    #expect(messages.contains { $0.contains(text) }, "no message has \(text): \(messages)")
  }
  for text in lacks {
    #expect(!messages.contains { $0.contains(text) }, "a message has \(text): \(messages)")
  }
}

/// The kit's JSON as the test support's, to compare.
func testJSON(_ value: WrappaExtensionKit.JSONValue) throws -> WrappaTestSupport.JSONValue {
  try WrappaTestSupport.JSONValue(text: value.jsonText)
}

func temporaryFolder(_ name: String) throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

/// A build's events, as `wrappa build --events json` prints them, gathered as they come.
final class EventLog: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [BuildEvent] = []

  func append(_ event: BuildEvent) { lock.withLock { events.append(event) } }

  var json: [WrappaTestSupport.JSONValue] {
    lock.withLock { events }.compactMap { try? testJSON($0.json) }
  }

  /// The events as the kit's JSON, as wrappa-events/1's schema reads them.
  var kitJSON: [WrappaExtensionKit.JSONValue] { lock.withLock { events }.map(\.json) }
}

/// Each of a build's events checked against wrappa-events/1's JSON Schema, strict, for a
/// case that's checked so (`checksEventsSchema`).
/// docs/swift-api.md § "The builder's events" - every event fits its JSON Schema
func checkEventsSchema(_ events: [WrappaExtensionKit.JSONValue], of fixture: FixtureCase) {
  guard checksEventsSchema(fixture) else { return }
  let schema: EventsSchema
  do {
    schema = try EventsSchema.load()
  } catch {
    Issue.record("wrappa-events/1's schema can't be read: \(error)")
    return
  }
  for (index, event) in events.enumerated() {
    if let problem = schema.problem(with: event) {
      Issue.record("event \(index) doesn't fit wrappa-events/1: \(problem)\n\(event.jsonText)")
    }
  }
}

/// Builds, cancelling the build from its own event handler at the first event that
/// matches `pattern` (as a subset), so the builder sees the cancellation before it goes on
/// (Tests/Fixtures/README.md, under "Events"). The build must end in `CancellationError`.
func buildCancelling(
  _ wrappa: Wrappa, _ request: BuildRequest, at pattern: WrappaTestSupport.JSONValue,
  onEvent: @escaping @Sendable (BuildEvent) -> Void
) async {
  let canceller = Canceller()
  let task = Task {
    try await wrappa.build(request) { event in
      onEvent(event)
      if !canceller.requested, let json = try? testJSON(event.json),
        JSONSubset.difference(expected: pattern, actual: json) == nil
      {
        canceller.cancel()
      }
    }
  }
  canceller.set(task)
  do {
    _ = try await task.value
    Issue.record("built, but the case cancels it at \(pattern)")
  } catch is CancellationError {
  } catch {
    Issue.record("cancelled at \(pattern), but failed otherwise: \(error)")
  }
  #expect(canceller.requested, "the build never reported an event matching \(pattern)")
}

/// Cancels a build's task, once it's known, when asked: an event may ask before it is.
final class Canceller: @unchecked Sendable {
  private let lock = NSLock()
  private var task: Task<StagedApp, Error>?
  private var asked = false

  /// Whether it's been asked to cancel.
  var requested: Bool { lock.withLock { asked } }

  func cancel() {
    let task = lock.withLock { () -> Task<StagedApp, Error>? in
      asked = true
      return self.task
    }
    task?.cancel()
  }

  func set(_ task: Task<StagedApp, Error>) {
    if lock.withLock({ () -> Bool in
      self.task = task
      return asked
    }) {
      task.cancel()
    }
  }
}
