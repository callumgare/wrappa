import Foundation
import WrappaExtensionKit

/// `wrappa-test-handler`'s rules mode: a handler that answers each request by the first
/// rule it matches, whatever came before it, so a case doesn't depend on how many
/// processes wrappa uses or in what order it asks (Tests/Fixtures/README.md, under
/// "Handlers in a `.wap` file"). A rules file is a JSON list, each rule an object:
///
/// - `when`: a pattern a request must match, as a subset (`$any`, `$absent`, `$matches`);
/// - `answer`: the response's own properties (`type` and `id` are added), such as
///   `{"statements": […]}` or `{"error": "…"}`, each `${NAME}` in its strings replaced by a
///   variable the rule's work has: `REQUEST_<NAME>`, the request's own text properties
///   (`${REQUEST_TEMP}/patch.zip`, `${REQUEST_SOURCE}`), and each `as`;
/// - `stderr`, optionally: a line written to standard error before it answers;
/// - `times`, optionally: how many times the case expects it matched, checked by the
///   runner from the log, not here;
/// - `do`, optionally: what it does before it answers, in order, as an execute step's
///   work does (`RulesWork.swift`): its own requests to wrappa (`call`, `download`,
///   `trigger`, …) with the response each must get, `/bin/sh` scripts, waiting for
///   wrappa's next request (`await`) and answering it, a line to standard error, hanging
///   until it's ended, or exiting with the request unanswered.
///
/// It answers `hello` with `wrappa-extension/1`, writes `rules: <program> rule <n>` (n
/// from 1) to standard error for each request a rule answers, and, for a request no rule
/// matches, `rules: <program> no rule for <request>`, answering it with an `error`. It
/// exits once wrappa closes its end.
struct Rules {
  let rules: [JSONValue]
  let channel: Channel
  let program: String

  /// The handler's own path, for a rule's work (`SCRIPT_PATH`): a rules script's, or
  /// this program's.
  let path: String

  init(file: URL, channel: Channel, program: String, path: String) throws {
    try self.init(
      text: String(contentsOf: file, encoding: .utf8), channel: channel, program: program,
      path: path)
  }

  /// Rules from text: a rules file's, or a rules script's after its `#!` line.
  init(text: String, channel: Channel, program: String, path: String) throws {
    guard case .array(let rules) = try JSONValue(json: text) else {
      throw RulesError.notAList
    }
    self.rules = rules
    self.channel = channel
    self.program = program
    self.path = path
  }

  enum RulesError: Error { case notAList }

  /// Answers until wrappa closes its end; returns the exit status.
  func run() -> Int32 {
    var greeted = false
    while true {
      switch channel.readLine() {
      case .end: return 0
      case .failed(let why):
        Replay.log("rules: \(program) \(why)")
        return 3
      case .line(let text):
        guard let message = try? JSONValue(json: text) else {
          Replay.log("rules: \(program) not JSON: \(text)")
          return 3
        }
        if message["type"] == "hello", !greeted {
          greeted = true
          let offered = message["protocols"]?.arrayValue ?? []
          if offered.contains("wrappa-extension/1") {
            channel.writeLine(
              JSONValue.object(["type": "hello", "protocol": "wrappa-extension/1"]).jsonText)
          } else {
            channel.writeLine(
              JSONValue.object(["type": "hello", "error": "rules: only wrappa-extension/1"])
                .jsonText)
            return 3
          }
          continue
        }
        if message["type"] == "response" {
          // An answer to a request a rule's work sent without waiting for it.
          Replay.log("rules: \(program) answered late \(text)")
          continue
        }
        answer(message, text: text)
      }
    }
  }

  /// Answers one request by the first rule it matches.
  private func answer(_ message: JSONValue, text: String) {
    let id = message["id"] ?? .null
    for (index, rule) in rules.enumerated() {
      guard let pattern = rule["when"], Self.mismatch(pattern, message, path: "$") == nil else {
        continue
      }
      if case .string(let line)? = rule["stderr"] { Replay.log(line) }
      Replay.log("rules: \(program) rule \(index + 1)")
      var work = RulesWork(
        channel: channel, program: program, path: path, request: message,
        answer: { next, text in self.answer(next, text: text) })
      if case .array(let steps)? = rule["do"] {
        switch work.perform(steps) {
        case .done: break
        case .failed(let why):
          Replay.log("rules: \(program) rule \(index + 1) failed: \(why)")
          channel.writeLine(
            JSONValue.object(["type": "response", "id": id, "error": .string("rules: \(why)")])
              .jsonText)
          return
        case .exit(let status): exit(status)
        }
      }
      var response: [String: JSONValue] =
        rule["answer"].map { RulesWork.filling($0, from: work.variables) }?.objectValue ?? [:]
      response["type"] = "response"
      response["id"] = id
      channel.writeLine(JSONValue.object(response).jsonText)
      return
    }
    Replay.log("rules: \(program) no rule for \(text)")
    channel.writeLine(
      JSONValue.object([
        "type": "response", "id": id, "error": "rules: no rule matches this request",
      ]).jsonText)
  }

  /// Whether a message matches a pattern, as JSONSubset compares: nil, or why not.
  static func mismatch(_ pattern: JSONValue, _ actual: JSONValue?, path: String) -> String? {
    if case .object(let object) = pattern, object.count == 1, let key = object.keys.first,
      key.hasPrefix("$")
    {
      switch (key, object[key]!) {
      case ("$any", _):
        return actual == nil ? "\(path): missing" : nil
      case ("$absent", _):
        return actual.map { "\(path): expected no key, found \($0)" }
      case ("$matches", .string(let regex)):
        guard case .string(let text)? = actual, let found = try? Regex(regex),
          text.contains(found)
        else { return "\(path): expected a match of /\(regex)/" }
        return nil
      default:
        return "\(path): \(key) isn't a pattern"
      }
    }
    guard let actual else { return "\(path): missing" }
    switch (pattern, actual) {
    case (.object(let expected), .object(let found)):
      for key in expected.keys.sorted() {
        if let why = mismatch(expected[key]!, found[key], path: "\(path).\(key)") { return why }
      }
      return nil
    case (.array(let expected), .array(let found)):
      guard expected.count == found.count else {
        return "\(path): expected \(expected.count) elements, found \(found.count)"
      }
      for (index, (item, other)) in zip(expected, found).enumerated() {
        if let why = mismatch(item, other, path: "\(path)[\(index)]") { return why }
      }
      return nil
    default:
      return pattern == actual ? nil : "\(path): expected \(pattern), found \(actual)"
    }
  }
}
