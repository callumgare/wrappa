import Foundation
import WrappaExtensionKit

/// A rule's `do`: the work `wrappa-test-handler`'s rules mode does before it answers a
/// request, as an execute step's work does (Tests/Fixtures/README.md, under "A rule's
/// work"). Each step is an object, one of:
///
/// - `{"request": {…}, "expect"?: <pattern>, "as"?: "<NAME>"}`: sends its own request
///   (`call`, `download`, `trigger`, `started`, `ready`, …: `type` and an `id` added),
///   filled in as an answer is (below), and waits for wrappa's response, which must match
///   `expect` as a subset (`$any`, `$absent`, `$matches`). With `as`, the response's `path`
///   (or the whole response, as JSON, without one) is given to the scripts after it as the
///   variable `NAME`.
/// - `{"send": {…}}`: sends its own request as `request` does, but doesn't wait for its
///   response: the work goes on, and may answer with it unanswered. A response read later
///   is logged and otherwise ignored.
/// - `{"sh": "<script>", "as"?: "<NAME>"}`: runs `/bin/sh -c <script>`, its error written
///   to this program's standard error, which must exit 0; its output too, or, with `as`,
///   kept as the variable `NAME`, a line break at its end taken off (a process id it
///   started, `echo $!`, for a `started` request's `{"$number": "${NAME}"}`). It's given,
///   besides this
///   program's environment, `TREE`, `TEMP` and `INPUT` (the request's, `INPUT` as JSON),
///   `INPUT_<NAME>` for each of the input's top-level properties that's text (`file` as
///   `INPUT_FILE`, `-` as `_`), `REQUEST_<NAME>` for each of the request's own top-level
///   properties that's text (`source` as `REQUEST_SOURCE`, `temp` as `REQUEST_TEMP`),
///   `SCRIPT_PATH` (the handler's own path: a rules script's) and each `as`.
/// - `{"await": <pattern>}`: waits for wrappa's next request to this process, which must
///   match the pattern as a subset, filled in as a request is (so
///   `{"action": "unwatch", "watch": "${REQUEST_ID}"}` names the request being worked
///   on), answers it by the rules, as any request is (a rule for it counts), then goes on:
///   how a `watch` rule waits for its `unwatch` before answering.
/// - `{"stderr": "<line>"}`: a line written to standard error.
/// - `{"hang": true}`: reads, answering nothing, until wrappa closes its end, then exits
///   0; or until it's ended by a signal.
/// - `{"exit": <status>}`: exits at once, the request unanswered.
///
/// A step that fails (a response not as expected, a script that exits non-zero) stops the
/// work, and the request is answered with an `error` saying why.
struct RulesWork {
  let channel: Channel
  let program: String
  let path: String
  let request: JSONValue
  /// Answers a request by the rules, as the rules mode answers any: for `await`.
  let answer: (JSONValue, String) -> Void
  /// The variables a script is given beyond its environment, and an answer's strings
  /// may name: the request's own (`REQUEST_<NAME>`) and each `as`.
  private(set) var variables: [String: String]
  private var sent = 0

  init(
    channel: Channel, program: String, path: String, request: JSONValue,
    answer: @escaping (JSONValue, String) -> Void = { _, _ in }
  ) {
    self.channel = channel
    self.program = program
    self.path = path
    self.request = request
    self.answer = answer
    self.variables = Self.requestVariables(request)
  }

  /// `REQUEST_<NAME>` for each of a request's top-level properties that's text or a whole
  /// number (`stop`'s `pid` as `REQUEST_PID`), `-` as `_`.
  static func requestVariables(_ request: JSONValue) -> [String: String] {
    var variables: [String: String] = [:]
    for (key, value) in request.objectValue ?? [:] {
      let name = "REQUEST_" + key.uppercased().replacingOccurrences(of: "-", with: "_")
      switch value {
      case .string(let text): variables[name] = text
      case .number(let number) where number == number.rounded():
        variables[name] = String(Int(number))
      default: break
      }
    }
    return variables
  }

  /// A rule's answer, or a request its work sends, with each `${NAME}` in its strings, of a
  /// variable it has (upper case, digits and `_`), replaced by its value; any other `${…}`
  /// is left as written. An object `{"$number": "<text>"}` is the number its text is once
  /// filled in (`{"$number": "${PID}"}`), or the text itself if it isn't one.
  static func filling(_ answer: JSONValue, from variables: [String: String]) -> JSONValue {
    if case .object(let object) = answer, object.count == 1,
      case .string(let written)? = object["$number"]
    {
      guard case .string(let text) = filling(.string(written), from: variables) else {
        return answer
      }
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return Double(trimmed).map { .number($0) } ?? .string(text)
    }
    switch answer {
    case .string(let text):
      guard text.contains("${") else { return answer }
      var result = ""
      var rest = Substring(text)
      while let start = rest.range(of: "${") {
        result += rest[..<start.lowerBound]
        let after = rest[start.upperBound...]
        if let end = after.firstIndex(of: "}"), let value = variables[String(after[..<end])] {
          result += value
          rest = after[after.index(after: end)...]
        } else {
          result += "${"
          rest = after
        }
      }
      return .string(result + rest)
    case .array(let items): return .array(items.map { filling($0, from: variables) })
    case .object(let object): return .object(object.mapValues { filling($0, from: variables) })
    default: return answer
    }
  }

  enum Outcome {
    case done
    case failed(String)
    case exit(Int32)
  }

  mutating func perform(_ steps: [JSONValue]) -> Outcome {
    for (index, step) in steps.enumerated() {
      let number = index + 1
      if case .object(let own)? = step["request"] {
        if let why = send(own, expecting: step["expect"], as: step["as"]?.stringValue) {
          return .failed("do \(number): \(why)")
        }
      } else if case .object(let own)? = step["send"] {
        sent += 1
        var message = Self.filling(.object(own), from: variables).objectValue ?? own
        message["type"] = "request"
        message["id"] = .string("\(program)-own-\(sent)")
        channel.writeLine(JSONValue.object(message).jsonText)
      } else if case .string(let script)? = step["sh"] {
        let name = step["as"]?.stringValue
        switch run(script, keepingOutput: name != nil) {
        case .failure(let why): return .failed("do \(number): \(why.text)")
        case .success(let output): if let name { variables[name] = output }
        }
      } else if let pattern = step["await"] {
        if let why = awaitRequest(Self.filling(pattern, from: variables)) {
          return .failed("do \(number): \(why)")
        }
      } else if case .string(let line)? = step["stderr"] {
        Replay.log(line)
      } else if step["hang"] != nil {
        while case .line = channel.readLine() {}
        return .exit(0)
      } else if case .number(let status)? = step["exit"] {
        return .exit(Int32(status))
      } else {
        return .failed("do \(number): not a step: \(step.jsonText)")
      }
    }
    return .done
  }

  /// Sends one of its own requests and reads wrappa's response to it.
  private mutating func send(
    _ own: [String: JSONValue], expecting pattern: JSONValue?, as name: String?
  ) -> String? {
    sent += 1
    let id = "\(program)-own-\(sent)"
    var message = Self.filling(.object(own), from: variables).objectValue ?? own
    message["type"] = "request"
    message["id"] = .string(id)
    channel.writeLine(JSONValue.object(message).jsonText)
    let action = own["action"]?.stringValue ?? "request"
    while true {
      switch channel.readLine() {
      case .end: return "wrappa closed its end before answering \(action)"
      case .failed(let why): return why
      case .line(let text):
        guard let response = try? JSONValue(json: text) else {
          return "not JSON, waiting for \(action)'s answer: \(text)"
        }
        guard response["type"] == "response", response["id"] == .string(id) else {
          return "sent something else while \(action) waited: \(text)"
        }
        Replay.log("rules: \(program) \(action) answered \(text)")
        if let pattern, let why = Rules.mismatch(pattern, response, path: "$") {
          return "\(action)'s answer: \(why)"
        }
        if let name {
          variables[name] = response["path"]?.stringValue ?? response.jsonText
        }
        return nil
      }
    }
  }

  /// Waits for wrappa's next request, which must match the pattern, and answers it by
  /// the rules. A response read meanwhile (to a request sent without waiting) is logged.
  private func awaitRequest(_ pattern: JSONValue) -> String? {
    while true {
      switch channel.readLine() {
      case .end: return "wrappa closed its end before sending what was awaited"
      case .failed(let why): return why
      case .line(let text):
        guard let message = try? JSONValue(json: text) else {
          return "not JSON, awaiting a request: \(text)"
        }
        if message["type"] == "response" {
          Replay.log("rules: \(program) answered late \(text)")
          continue
        }
        if let why = Rules.mismatch(pattern, message, path: "$") {
          return "awaited \(pattern.jsonText), but wrappa sent \(text): \(why)"
        }
        answer(message, text)
        return nil
      }
    }
  }

  /// Why a script failed.
  struct ScriptFailure: Error {
    let text: String
  }

  /// Runs a script with `/bin/sh`, its error to standard error, and its output too, or,
  /// `keepingOutput`, returned with a line break at its end taken off.
  private func run(_ script: String, keepingOutput: Bool) -> Result<String, ScriptFailure> {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script]
    var environment = ProcessInfo.processInfo.environment
    environment["TREE"] = request["tree"]?.stringValue ?? ""
    environment["TEMP"] = request["temp"]?.stringValue ?? ""
    environment["INPUT"] = request["input"]?.jsonText ?? "null"
    if case .object(let input)? = request["input"] {
      for case (let key, .string(let value)) in input {
        let name = key.uppercased().replacingOccurrences(of: "-", with: "_")
        environment["INPUT_\(name)"] = value
      }
    }
    environment["SCRIPT_PATH"] = path
    environment.merge(variables) { $1 }
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let output = Pipe()
    process.standardOutput = keepingOutput ? output : FileHandle.standardError
    process.standardError = FileHandle.standardError
    do {
      try process.run()
    } catch {
      return .failure(ScriptFailure(text: "couldn't start /bin/sh: \(error)"))
    }
    // Read until the end, which comes once the script and anything holding its output
    // have closed it: a program it starts in the background sends its output elsewhere.
    let kept = keepingOutput ? output.fileHandleForReading.readDataToEndOfFile() : Data()
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      return .failure(
        ScriptFailure(text: "the script exited \(process.terminationStatus): \(script)"))
    }
    var text = String(decoding: kept, as: UTF8.self)
    if text.hasSuffix("\n") { text.removeLast() }
    return .success(text)
  }
}
