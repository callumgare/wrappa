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
}
