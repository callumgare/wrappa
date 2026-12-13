import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// The handlers a `plan/`, `lint/`, `fmt/` or `build/` case's `.wap` file registers
/// (Tests/Fixtures/README.md, under "Handlers in a `.wap` file"): the test handler placed in
/// the case's copy, its replays and rules beside it or its rules scripts, and what's
/// checked once the case has run (the `handlers` log, the replays played, the rules
/// matched as often as they say, and no process left from the copy).
struct HandlerUses {
  let prepared: PreparedFixture
  let log = LogLines()
  /// The lines a build's steps wrote (its `output` events), where a handler's standard
  /// error goes while it does a step's work, for a rule's `times`.
  let output = OutputLines()

  /// Whether the case may run a handler: it places a replay, rules or a rules script, or
  /// its `.wap` file registers something (a program, a script, or a block, which costs only
  /// a look).
  var any: Bool {
    prepared.info["replay"] != nil || prepared.info["rules"] != nil
      || prepared.info["rules-script"] != nil
      || ((try? prepared.fixture.text("app.wap"))?.lowercased().contains("register ") ?? false)
  }

  /// A rules script: `#!` and the test handler's path, then the rules, placeholders
  /// replaced, mode 755, so the rules are the handler's own file, read in any sandbox
  /// and copied into an app alone (Tests/Fixtures/README.md, under "Handlers in a
  /// `.wap` file").
  static func writeRulesScript(
    at destination: URL, rules: URL, placeholders: [String: String]
  ) throws {
    let manager = FileManager.default
    try manager.createDirectory(
      at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    let ordered = placeholders.sorted { $0.key.count > $1.key.count }
    let text = ordered.reduce(try String(contentsOf: rules, encoding: .utf8)) {
      $0.replacingOccurrences(of: $1.key, with: $1.value)
    }
    let script = "#!\(try testHandlerProgram().path(percentEncoded: false))\n" + text
    try Data(script.utf8).write(to: destination)
    try manager.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: destination.path(percentEncoded: false))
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
    if case .object(let scripts)? = prepared.info["rules-script"] {
      for case (let path, .string(let file)) in scripts {
        try Self.writeRulesScript(
          at: copy.appending(path: path), rules: copy.appending(path: file),
          placeholders: prepared.fixture.placeholders)
      }
    }
  }

  /// Keeps a build's output lines, for a rule's `times`.
  func record(_ event: BuildEvent) {
    if event.kind == .output, let line = event.fields["line"]?.stringValue {
      output.append(line)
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
    let outputLines = output.lines
    let placed = [prepared.info["rules"], prepared.info["rules-script"]].compactMap {
      if case .object(let handlers)? = $0 { handlers } else { nil }
    }
    for handlers in placed {
      for case (let path, .string(let file)) in handlers {
        let program = URL(fileURLWithPath: path).lastPathComponent
        #expect(
          !(messages + outputLines).contains { $0.contains("rules: \(program) no rule for") },
          "a request no rule of \(file) matched:\n\(shown)\n\(outputLines.joined(separator: "\n"))")
        guard
          case .array(let rules) = try WrappaTestSupport.JSONValue(
            data: Data(contentsOf: fixture.file(file)))
        else { continue }
        for (index, rule) in rules.enumerated() {
          guard let times = rule["times"]?.numberValue else { continue }
          // A request asked while planning is in the log; one a step's work answers, in
          // the step's output. Counted where it's found, never twice.
          let suffix = "rules: \(program) rule \(index + 1)"
          let matched = max(
            messages.filter { $0.hasSuffix(suffix) }.count,
            outputLines.filter { $0.hasSuffix(suffix) }.count)
          #expect(
            matched == Int(times),
            "\(file)'s rule \(index + 1) matched \(matched) times, not \(Int(times)):\n\(shown)"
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

/// A build's output lines, gathered as they come.
final class OutputLines: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [String] = []

  func append(_ line: String) { lock.withLock { kept.append(line) } }

  var lines: [String] { lock.withLock { kept } }
}
