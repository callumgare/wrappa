import Foundation
import WrappaExtensionKit

/// `wrappa-test-handler`'s replay mode: a scripted handler that plays a transcript
/// (Tests/Fixtures/handlers/README.md). It speaks the protocol by hand, not through the
/// kit, so a transcript can send what the kit never would: a version wrappa doesn't
/// offer, a message it doesn't understand, a line that isn't JSON.
///
/// Each line of a transcript is one object:
///
/// - `{"→": <pattern>}`: wrappa must send a message matching the pattern, as a subset,
///   `{"$capture": "<k>"}` keeping what's there and `{"$ref": "<k>"}` matching it again.
///   With `"or-end": true`, wrappa may close its end here instead, which ends the replay.
/// - `{"←": <message>}`: sent as one line, each `{"$ref": "<k>"}` replaced.
/// - `{"←raw": "<text>"}`: sent as written, then a line break.
/// - `{"stdout": "<text>"}`, `{"stderr": "<text>"}`: a line written to either.
/// - `{"→end": true}`: wrappa must close its end here.
/// - `{"none-within": <seconds>}`: wrappa must send nothing for that long.
/// - `{"hang": true}`: nothing more is read or sent until the process is ended, or until
///   wrappa, its parent, is gone, when it exits 1.
/// - `{"exit": <status>}`: exits at once.
///
/// It writes `replay: done` to standard error once its last `→` line has matched (before
/// what follows it is played), and `replay: mismatch at line <n>: <why>` when wrappa
/// sends something else, answering that message's request (or `hello`) with an `error`
/// and exiting 3.
struct Replay {
  let lines: [JSONValue]
  let channel: Channel
  var captures: [String: JSONValue] = [:]

  init(transcript: URL, channel: Channel) throws {
    let text = try String(contentsOf: transcript, encoding: .utf8)
    lines = try text.split(separator: "\n", omittingEmptySubsequences: true)
      .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
      .map { try JSONValue(json: String($0)) }
    self.channel = channel
  }

  /// Plays the transcript; returns the exit status.
  mutating func run() -> Int32 {
    let lastExpected = lines.lastIndex { $0["→"] != nil || $0["→end"] != nil }
    if lastExpected == nil { Self.log("replay: done") }
    for (index, line) in lines.enumerated() {
      let number = index + 1
      if let status = play(line, number: number) { return status }
      if index == lastExpected { Self.log("replay: done") }
    }
    // Once the transcript is played, wrappa may only close its end.
    switch channel.readLine() {
    case .end: return 0
    case .line(let text): return mismatch(lines.count + 1, "a message after the end: \(text)", text)
    case .failed(let why): return mismatch(lines.count + 1, why, nil)
    }
  }

  /// Plays one line: nil to go on, or the status to exit with.
  private mutating func play(_ line: JSONValue, number: Int) -> Int32? {
    if let pattern = line["→"] {
      return expect(pattern, orEnd: line["or-end"] == .bool(true), number: number)
    } else if line["→end"] != nil {
      switch channel.readLine() {
      case .end: return nil
      case .line(let text): return mismatch(number, "expected the end, got \(text)", text)
      case .failed(let why): return mismatch(number, why, nil)
      }
    } else if let seconds = line["none-within"]?.numberValue {
      if let text = channel.lineArriving(within: seconds) {
        return mismatch(number, "expected nothing for \(seconds) s, got \(text)", text)
      }
      return nil
    } else if line["hang"] != nil {
      Self.hang()
    } else if let status = line["exit"]?.intValue {
      return Int32(status)
    }
    return send(line, number: number)
  }

  /// Waits to be ended. Its parent is wrappa, which never runs as launchd's pid 1: once
  /// the parent is 1, wrappa has gone without ending it (a test process that died), and
  /// no one else will (docs/implementation-notes.md § "What a test run leaves running").
  private static func hang() -> Never {
    while getppid() != 1 { sleep(1) }
    exit(1)
  }

  /// Reads wrappa's next message and matches it.
  private mutating func expect(_ pattern: JSONValue, orEnd: Bool, number: Int) -> Int32? {
    switch channel.readLine() {
    case .end:
      if orEnd {
        Self.log("replay: done")
        return 0
      }
      return mismatch(number, "wrappa closed its end; expected \(pattern)", nil)
    case .failed(let why):
      return mismatch(number, why, nil)
    case .line(let text):
      guard let message = try? JSONValue(json: text) else {
        return mismatch(number, "not JSON: \(text)", text)
      }
      if let why = match(pattern, message, path: "$") {
        return mismatch(number, "\(why); expected \(pattern), got \(text)", text)
      }
      return nil
    }
  }

  /// Sends a line to wrappa, or writes one to standard output or error.
  private func send(_ line: JSONValue, number: Int) -> Int32? {
    if let message = line["←"] {
      channel.writeLine(replacingRefs(message).jsonText)
    } else if case .string(let raw)? = line["←raw"] {
      channel.writeLine(raw)
    } else if case .string(let text)? = line["stdout"] {
      FileHandle.standardOutput.write(Data((text + "\n").utf8))
    } else if case .string(let text)? = line["stderr"] {
      Self.log(text)
    } else {
      Self.log("replay: line \(number) isn't a transcript line: \(line)")
      return 2
    }
    return nil
  }

  /// Says what didn't match, answers the message with an `error` if it can be answered,
  /// and gives the status to exit with.
  private func mismatch(_ number: Int, _ why: String, _ text: String?) -> Int32 {
    Self.log("replay: mismatch at line \(number): \(why)")
    if let text, let message = try? JSONValue(json: text) {
      if message["type"] == "hello" {
        channel.writeLine(
          JSONValue.object(["type": "hello", "error": .string("replay: \(why)")]).jsonText)
      } else if message["type"] == "request", let id = message["id"] {
        channel.writeLine(
          JSONValue.object(["type": "response", "id": id, "error": .string("replay: \(why)")])
            .jsonText)
      }
    }
    return 3
  }

  /// Whether a message matches a pattern, as JSONSubset compares: nil, or why not.
  private mutating func match(_ pattern: JSONValue, _ actual: JSONValue?, path: String)
    -> String?
  {
    if case .object(let object) = pattern, object.count == 1,
      let key = object.keys.first, key.hasPrefix("$")
    {
      return matchSpecial(key, object[key]!, actual, path: path)
    }
    guard let actual else { return "\(path): missing" }
    switch (pattern, actual) {
    case (.object(let expected), .object(let found)):
      for key in expected.keys.sorted() {
        if let why = match(expected[key]!, found[key], path: "\(path).\(key)") { return why }
      }
      return nil
    case (.array(let expected), .array(let found)):
      guard expected.count == found.count else {
        return "\(path): expected \(expected.count) elements, found \(found.count)"
      }
      for (index, (item, other)) in zip(expected, found).enumerated() {
        if let why = match(item, other, path: "\(path)[\(index)]") { return why }
      }
      return nil
    default:
      return pattern == actual ? nil : "\(path): expected \(pattern), found \(actual)"
    }
  }

  /// A pattern's `$any`, `$absent`, `$capture`, `$ref` or `$matches`.
  private mutating func matchSpecial(
    _ key: String, _ value: JSONValue, _ actual: JSONValue?, path: String
  ) -> String? {
    switch (key, value) {
    case ("$any", _):
      return actual == nil ? "\(path): missing" : nil
    case ("$absent", _):
      return actual.map { "\(path): expected no key, found \($0)" }
    case ("$capture", .string(let name)):
      guard let actual else { return "\(path): missing" }
      captures[name] = actual
      return nil
    case ("$ref", .string(let name)):
      guard let captured = captures[name] else { return "\(path): nothing captured as \(name)" }
      return actual == captured ? nil : "\(path): expected \(captured)"
    case ("$matches", .string(let regex)):
      guard case .string(let text)? = actual, let found = try? Regex(regex), text.contains(found)
      else { return "\(path): expected a match of /\(regex)/" }
      return nil
    default:
      return "\(path): \(key) isn't a pattern"
    }
  }

  /// A message to send, each `{"$ref": "<k>"}` replaced by what was captured.
  private func replacingRefs(_ value: JSONValue) -> JSONValue {
    switch value {
    case .object(let object):
      if object.count == 1, case .string(let key)? = object["$ref"] {
        return captures[key] ?? .null
      }
      return .object(object.mapValues(replacingRefs))
    case .array(let array):
      return .array(array.map(replacingRefs))
    default:
      return value
    }
  }

  static func log(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
  }
}

/// The protocol's descriptor: lines in, lines out.
final class Channel {
  enum Read {
    case line(String)
    case end
    case failed(String)
  }

  let descriptor: Int32
  private var buffer: [UInt8] = []
  private var ended = false

  init(descriptor: Int32) {
    self.descriptor = descriptor
  }

  /// The next line wrappa sent, without its line break.
  func readLine() -> Read {
    while true {
      if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
        let line = String(decoding: buffer[..<newline], as: UTF8.self)
        buffer.removeSubrange(...newline)
        return .line(line)
      }
      if ended { return buffer.isEmpty ? .end : .failed("a last line with no line break") }
      var chunk = [UInt8](repeating: 0, count: 65536)
      let count = read(descriptor, &chunk, chunk.count)
      if count < 0 {
        if errno == EINTR { continue }
        return .failed("reading the descriptor: \(String(cString: strerror(errno)))")
      }
      if count == 0 {
        ended = true
      } else {
        buffer += chunk[..<count]
      }
    }
  }

  /// A line, if one arrives (or the end) within the time given.
  func lineArriving(within seconds: Double) -> String? {
    if buffer.contains(UInt8(ascii: "\n")) || ended {
      if case .line(let text) = readLine() { return text }
      return "the end"
    }
    var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
    let ready = poll(&poller, 1, Int32(seconds * 1000))
    guard ready > 0 else { return nil }
    switch readLine() {
    case .line(let text): return text
    case .end: return "the end"
    case .failed(let why): return why
    }
  }

  /// Writes a line. A write after wrappa has closed its end raises `SIGPIPE`, which ends
  /// the process, as the handler is spawned with signals at their defaults.
  func writeLine(_ text: String) {
    let bytes = Array((text + "\n").utf8)
    var written = 0
    while written < bytes.count {
      let count = bytes[written...].withUnsafeBytes {
        write(descriptor, $0.baseAddress, $0.count)
      }
      if count < 0 {
        if errno == EINTR { continue }
        Replay.log("replay: writing the descriptor: \(String(cString: strerror(errno)))")
        return
      }
      written += count
    }
  }
}
