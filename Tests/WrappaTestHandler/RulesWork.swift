import Foundation
import WrappaExtensionKit

/// A rule's `do`: the work `wrappa-test-handler`'s rules mode does before it answers a
/// request, as an execute step's work does (Tests/Fixtures/README.md, under "A rule's
/// work"). Each step is an object, one of:
///
/// - `{"request": {…}, "expect"?: <pattern>, "as"?: "<NAME>"}`: sends its own request
///   (`call`, `download`, `trigger`, `started`, `ready`, …: `type` and an `id` added) and
///   waits for wrappa's response, which must match `expect` as a subset (`$any`,
///   `$absent`, `$matches`). With `as`, the response's `path` (or the whole response, as
///   JSON, without one) is given to the scripts after it as the variable `NAME`.
/// - `{"sh": "<script>"}`: runs `/bin/sh -c <script>`, its output and error written to
///   this program's standard error, which must exit 0. It's given, besides this
///   program's environment, `TREE`, `TEMP` and `INPUT` (the request's, `INPUT` as JSON),
///   `INPUT_<NAME>` for each of the input's top-level properties that's text (`file` as
///   `INPUT_FILE`, `-` as `_`), `SCRIPT_PATH` (the handler's own path: a rules script's)
///   and each `as`.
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
  private var variables: [String: String] = [:]
  private var sent = 0

  init(channel: Channel, program: String, path: String, request: JSONValue) {
    self.channel = channel
    self.program = program
    self.path = path
    self.request = request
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
      } else if case .string(let script)? = step["sh"] {
        if let why = run(script) { return .failed("do \(number): \(why)") }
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
    var message = own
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

  /// Runs a script with `/bin/sh`, its output and error to standard error.
  private func run(_ script: String) -> String? {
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
    process.standardOutput = FileHandle.standardError
    process.standardError = FileHandle.standardError
    do {
      try process.run()
    } catch {
      return "couldn't start /bin/sh: \(error)"
    }
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      return "the script exited \(process.terminationStatus): \(script)"
    }
    return nil
  }
}
