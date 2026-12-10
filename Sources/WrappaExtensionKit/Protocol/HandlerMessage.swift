import Foundation

/// The protocol versions this kit, and wrappa, speak, best first
/// (docs/extensions/extension-protocol.md § "The handshake").
package let spokenProtocols = ["wrappa-extension/1"]

/// One message of the extension protocol: a line of JSON, an object with a `type`
/// (docs/extensions/extension-protocol.md § "Messages").
public enum HandlerMessage: Sendable, Hashable {
  case hello(Hello)
  case request(HandlerRequest)
  case response(HandlerResponse)

  /// `hello`: wrappa's offer, the handler's reply choosing one, or its refusal
  /// (docs/extensions/extension-protocol.md § "The handshake").
  public enum Hello: Sendable, Hashable {
    /// The versions wrappa speaks, best first.
    case offer([String])
    /// The one the handler chose, and optionally its revision.
    case reply(protocol: String, revision: String?)
    /// None it can speak.
    case refusal(String)
  }

  /// Reads a line. A line that isn't a JSON object with a `type` this protocol has, or
  /// whose reserved fields aren't what they must be, is a protocol error naming it.
  public init(line: String) throws {
    guard let json = try? JSONValue(json: line), case .object(let object) = json else {
      throw HandlerProtocolError("a line that isn't a JSON object: \(Self.shown(line))")
    }
    switch object["type"] {
    case "hello"?:
      if case .string(let error)? = object["error"] {
        self = .hello(.refusal(error))
      } else if case .array(let offered)? = object["protocols"] {
        self = .hello(.offer(offered.compactMap(\.stringValue)))
      } else if case .string(let chosen)? = object["protocol"] {
        self = .hello(.reply(protocol: chosen, revision: object["revision"]?.stringValue))
      } else {
        throw HandlerProtocolError(
          "a hello with neither a protocol nor an error: \(Self.shown(line))")
      }
    case "request"?:
      self = .request(try HandlerRequest(object, line: line))
    case "response"?:
      guard case .string(let id)? = object["id"] else {
        throw HandlerProtocolError("a response with no id (an id is text): \(Self.shown(line))")
      }
      var properties = object
      for key in ["type", "id"] { properties[key] = nil }
      self = .response(HandlerResponse(id: id, properties: properties))
    case .string(let type)?:
      throw HandlerProtocolError(
        "a message of a type it doesn't understand, \(type): \(Self.shown(line))")
    default:
      throw HandlerProtocolError("a message with no type: \(Self.shown(line))")
    }
  }

  /// The message as one line of JSON, without its line break. JSON escapes a line break
  /// in a string, so one message is always one line.
  public var line: String { json.jsonText }

  /// The message as JSON.
  public var json: JSONValue {
    switch self {
    case .hello(.offer(let versions)):
      return ["type": "hello", "protocols": .array(versions.map(JSONValue.string))]
    case .hello(.reply(let chosen, let revision)):
      var object: [String: JSONValue] = ["type": "hello", "protocol": .string(chosen)]
      if let revision { object["revision"] = .string(revision) }
      return .object(object)
    case .hello(.refusal(let error)):
      return ["type": "hello", "error": .string(error)]
    case .request(let request):
      return request.json
    case .response(let response):
      var object = response.properties
      object["type"] = "response"
      object["id"] = .string(response.id)
      return .object(object)
    }
  }

  /// A line as a message names it: cut short when it's long.
  /// A line as a message shows it: its first 200 characters, not all of one that may be
  /// 64 MiB.
  static func shown(_ line: String) -> String {
    let head = line.prefix(201)
    return head.count > 200 ? String(head.prefix(200)) + "…" : line
  }
}

/// The extension point a request is for (docs/extensions/extension-protocol.md
/// § "Requests and responses"). A struct of values, not an enum, so a provider this
/// version doesn't know is still read, and answered with an error.
public struct Provider: Sendable, Hashable, RawRepresentable, CustomStringConvertible,
  ExpressibleByStringLiteral
{
  public var rawValue: String

  public init(stringLiteral value: String) {
    rawValue = value
  }

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public var description: String { rawValue }

  public static let instruction = Provider(rawValue: "instruction")
  public static let unpacker = Provider(rawValue: "unpacker")
  public static let pathScheme = Provider(rawValue: "path-scheme")
  public static let editor = Provider(rawValue: "editor")
  public static let commandRunner = Provider(rawValue: "command-runner")
  public static let mountType = Provider(rawValue: "mount-type")
  public static let tool = Provider(rawValue: "tool")
  public static let watchable = Provider(rawValue: "watchable")

  /// Whether its registrations have names, which every request to one carries: an
  /// unpacker, an editor and a command runner register none, so `name` is free for an
  /// action's own use (an unpacker's `match` names the archive).
  public var registersNames: Bool {
    ![Provider.unpacker, .editor, .commandRunner].contains(self)
  }
}

/// When a request is sent, a struct of values, as a provider is:
/// docs/extensions/extension-protocol.md § "Requests and responses"
public struct ProtocolPhase: Sendable, Hashable, RawRepresentable, CustomStringConvertible,
  ExpressibleByStringLiteral
{
  public var rawValue: String

  public init(stringLiteral value: String) {
    rawValue = value
  }

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public var description: String { rawValue }

  public static let lint = ProtocolPhase(rawValue: "lint")
  public static let plan = ProtocolPhase(rawValue: "plan")
  public static let build = ProtocolPhase(rawValue: "build")
  public static let launch = ProtocolPhase(rawValue: "launch")
  public static let tool = ProtocolPhase(rawValue: "tool")
}

/// A request, either way: wrappa's carry a provider, a phase and, for a registration
/// with one, a name; a handler's own carry only an action
/// (docs/extensions/extension-protocol.md § "The handler's requests").
public struct HandlerRequest: Sendable, Hashable {
  /// The sender's own id for it, which its response carries. Always text.
  public var id: String
  public var provider: Provider?
  public var action: String
  public var phase: ProtocolPhase?
  /// The name the handler was registered under, for a registration with one.
  public var name: String?
  /// The action's own properties, beside the reserved ones.
  public var properties: [String: JSONValue]

  public init(
    id: String, provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue]
  ) {
    self.id = id
    self.provider = provider
    self.action = action
    self.phase = phase
    self.name = name
    self.properties = properties
  }

  init(_ object: [String: JSONValue], line: String) throws {
    guard case .string(let id)? = object["id"] else {
      throw HandlerProtocolError(
        "a request with no id (an id is text): \(HandlerMessage.shown(line))")
    }
    guard case .string(let action)? = object["action"] else {
      throw HandlerProtocolError("a request with no action: \(HandlerMessage.shown(line))")
    }
    self.id = id
    self.action = action
    provider = object["provider"]?.stringValue.map(Provider.init(rawValue:))
    phase = object["phase"]?.stringValue.map(ProtocolPhase.init(rawValue:))
    var properties = object
    for key in ["type", "id", "provider", "action", "phase"] { properties[key] = nil }
    // `name` is reserved only for a registration with one.
    if let provider, provider.registersNames {
      name = properties.removeValue(forKey: "name")?.stringValue
    }
    self.properties = properties
  }

  /// The request as JSON: its action's properties at the top level, beside the
  /// reserved names.
  public var json: JSONValue {
    var object = properties
    object["type"] = "request"
    object["id"] = .string(id)
    object["action"] = .string(action)
    if let provider { object["provider"] = .string(provider.rawValue) }
    if let phase { object["phase"] = .string(phase.rawValue) }
    if let name { object["name"] = .string(name) }
    return .object(object)
  }
}

/// A response, either way: the id of the request it answers, then the action's own
/// properties, or `error`.
public struct HandlerResponse: Sendable, Hashable {
  public var id: String
  public var properties: [String: JSONValue]

  public init(id: String, properties: [String: JSONValue]) {
    self.id = id
    self.properties = properties
  }

  /// A response refusing or failing its request.
  public static func error(_ id: String, _ message: String) -> HandlerResponse {
    HandlerResponse(id: id, properties: ["error": .string(message)])
  }

  /// Its `error`, if it refuses or fails its request.
  public var error: String? {
    guard let error = properties["error"] else { return nil }
    return error.stringValue ?? error.jsonText
  }
}

/// A message, or a line, that breaks the protocol.
public struct HandlerProtocolError: Error, Sendable, Hashable, CustomStringConvertible {
  public var message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
}

/// Splits what's read from a descriptor into lines, `\n`-ended, as UTF-8. A line longer
/// than `limit` bytes is a protocol error, so a handler can't make wrappa hold an
/// unbounded line (64 MiB on wrappa's side).
package struct LineReader: Sendable {
  /// The most a line may hold, in bytes.
  package let limit: Int
  private var buffer: [UInt8] = []
  /// How much of the buffer is known to hold no line break.
  private var scanned = 0

  package init(limit: Int = 64 << 20) {
    self.limit = limit
  }

  /// The lines a chunk completes, without their line breaks.
  package mutating func append(_ chunk: [UInt8]) throws -> [String] {
    buffer += chunk
    var lines: [String] = []
    var start = 0
    var from = scanned
    while let index = Self.newline(in: buffer, from: from) {
      guard index - start <= limit else { break }
      lines.append(String(decoding: buffer[start..<index], as: UTF8.self))
      start = index + 1
      from = start
    }
    if start > 0 { buffer.removeSubrange(..<start) }
    scanned = buffer.count
    if buffer.count > limit {
      throw HandlerProtocolError("a line longer than \(limit) bytes")
    }
    return lines
  }

  /// What's left without a line break.
  package var rest: [UInt8] { buffer }

  /// The first line break at or after `from`, found with `memchr`, as a line may be long.
  private static func newline(in buffer: [UInt8], from: Int) -> Int? {
    guard from < buffer.count else { return nil }
    return buffer.withUnsafeBufferPointer { bytes -> Int? in
      guard let base = bytes.baseAddress,
        let found = memchr(base + from, Int32(UInt8(ascii: "\n")), bytes.count - from)
      else { return nil }
      return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
    }
  }
}
