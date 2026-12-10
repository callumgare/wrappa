import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// The handlers a `plan/`, `lint/` or `fmt/` case's Wrappfile registers
/// (Tests/Fixtures/README.md, under "Handlers in a Wrappfile"): the test handler placed in
/// the case's copy, its replays and rules beside it, and what's checked once the case has
/// run (the `handlers` log, the replays played, the rules matched as often as they say,
/// and no process left from the copy).
struct HandlerUses {
  let prepared: PreparedFixture
  let log = LogLines()

  /// Whether the case may run a handler: it places a replay or rules, or its Wrappfile
  /// registers something (a program, a script, or a block, which costs only a look).
  var any: Bool {
    prepared.info["replay"] != nil || prepared.info["rules"] != nil
      || ((try? prepared.fixture.text("Wrappfile"))?.lowercased().contains("register ") ?? false)
  }

  /// Places `replay`'s and `rules`' copies of the test handler, each its file beside it:
  /// `<path>.replay.jsonl` or `<path>.rules.json`.
  func place() throws {
    let copy = prepared.fixture.folder
    for (key, suffix) in [("replay", ".replay.jsonl"), ("rules", ".rules.json")] {
      guard case .object(let handlers)? = prepared.info[key] else { continue }
      for case (let path, .string(let file)) in handlers {
        let destination = copy.appending(path: path)
        let manager = FileManager.default
        try manager.createDirectory(
          at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A hard link where it can be, not a copy: a new copy's first run waits for macOS
        // to check it.
        do {
          try manager.linkItem(at: try testHandlerProgram(), to: destination)
        } catch {
          try manager.copyItem(at: try testHandlerProgram(), to: destination)
        }
        try manager.copyItem(
          at: copy.appending(path: file),
          to: URL(fileURLWithPath: destination.path(percentEncoded: false) + suffix))
      }
    }
  }

  /// What's checked once the case has run, its `Wrappa`'s handlers ended: `log.json`
  /// (if any), each replay played to its end, each rule's `times`, no request no rule
  /// answered, and no process running from the case's copy (any found is killed).
  func check() throws {
    let fixture = prepared.fixture
    let lines = log.json
    let messages = lines.compactMap { line -> String? in
      guard line["category"] == .string("handlers"), case .string(let text)? = line["message"]
      else { return nil }
      return text
    }
    let shown = messages.joined(separator: "\n")
    if FileManager.default.fileExists(atPath: fixture.file("log.json").path(percentEncoded: false))
    {
      let expected = try fixture.expectedJSON("log.json")
      let difference = JSONSubset.eventsDifference(expected: expected, events: lines)
      #expect(difference == nil, "\(difference!)\nlog:\n\(shown)")
    }
    if prepared.info["replay"] != nil {
      #expect(
        messages.contains { $0.contains("replay: done") },
        "the replay never matched its last line:\n\(shown)")
      #expect(!messages.contains { $0.contains("replay: mismatch") }, "\(shown)")
    }
    if case .object(let handlers)? = prepared.info["rules"] {
      for case (let path, .string(let file)) in handlers {
        let program = URL(fileURLWithPath: path).lastPathComponent
        #expect(
          !messages.contains { $0.contains("rules: \(program) no rule for") },
          "a request no rule of \(file) matched:\n\(shown)")
        guard
          case .array(let rules) = try WrappaTestSupport.JSONValue(
            data: Data(contentsOf: fixture.file(file)))
        else { continue }
        for (index, rule) in rules.enumerated() {
          guard let times = rule["times"]?.numberValue else { continue }
          let matched = messages.filter { $0.hasSuffix("rules: \(program) rule \(index + 1)") }
          #expect(
            matched.count == Int(times),
            "\(file)'s rule \(index + 1) matched \(matched.count) times, not \(Int(times)):\n\(shown)"
          )
        }
      }
    }
    // Only a copy's: a case used where it is is in the checkout, whose path another
    // program (an editor) may have in its arguments.
    guard prepared.copy != nil else { return }
    let left = leftovers(of: fixture.folder)
    killLeftovers(of: fixture.folder)
    #expect(left.isEmpty, "processes left running from \(fixture.folder.path): \(left)")
  }
}
