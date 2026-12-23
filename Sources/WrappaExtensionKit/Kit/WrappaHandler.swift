import Foundation

/// A handler written with the kit: a type serving one registration of an extension
/// point, answered with a fresh value for each request
/// (docs/extensions/swift-handlers.md § "When it's planned, built and linted").
public protocol WrappaHandler: Sendable {
  /// The handler's own revision of its code, sent in `hello`'s reply. A type is used
  /// in-process only when its revision is the program's, so one with none never is
  /// (docs/swift-api.md § "In-process handlers").
  static var revision: String? { get }
}

extension WrappaHandler {
  public static var revision: String? { nil }
}

/// One program serving several registrations, of one extension point or several: a
/// request is answered by the listed type of its provider and name, and with an `error`
/// for one none serves (docs/extensions/swift-handlers.md § "One program, several handlers").
///
/// ```swift
/// @main struct FontTools: WrappaHandlerProgram {
///   static let handlers: [any WrappaHandler.Type] = [InstallFonts.self, ListFonts.self]
/// }
/// ```
public protocol WrappaHandlerProgram {
  /// The program's revision, sent in `hello`'s reply.
  static var revision: String? { get }
  /// The types it serves.
  static var handlers: [any WrappaHandler.Type] { get }
}

extension WrappaHandlerProgram {
  public static var revision: String? { nil }

  /// Serves the program's types over the protocol's descriptor until wrappa closes it
  /// (docs/extensions/protocol/messages.md § "Messages").
  public static func main() async {
    await HandlerMain.serve(HandlerServer(program: Self.self))
  }
}

extension WrappaHandler {
  /// Serves the type alone over the protocol's descriptor until wrappa closes it,
  /// whatever name it's registered under.
  public static func main() async {
    await HandlerMain.serve(HandlerServer(handler: Self.self))
  }
}

/// An option of an instruction a use calls: its name, and a value unless it's given
/// bare (`--unpack`).
public struct CallOption: Sendable, Hashable {
  public var name: String
  public var value: JSONValue?

  public init(_ name: String, _ value: JSONValue? = nil) {
    self.name = name
    self.value = value
  }

  /// As a use's `options` hold it: `{"name", "value"?}`.
  public var json: JSONValue {
    var object: [String: JSONValue] = ["name": .string(name)]
    if let value { object["value"] = value }
    return .object(object)
  }
}

/// A signal a use declared, which its work triggers
/// (docs/extensions/protocol/needs.md § "`trigger`: a code instruction's signal").
public struct SignalHandle: Sendable {
  /// Its name, as the handler declared it.
  public let name: String
  private let send: @Sendable ([String: JSONValue]) async throws -> Void

  package init(name: String, send: @escaping @Sendable ([String: JSONValue]) async throws -> Void) {
    self.name = name
    self.send = send
  }

  /// Triggers it with its data, an object of its fields, once wrappa has it.
  public func trigger(_ data: [String: JSONValue]) async throws {
    try await send(data)
  }
}

/// What a context answers for something it doesn't do: wrappa's own instructions' contexts
/// take none of a third party's declarations.
struct NotOffered: Error, CustomStringConvertible {
  var what: String
  var description: String { "\(what) isn't offered to wrappa's own instructions" }
}

extension StepContext {
  public func fsAccess(program: String) async throws {
    throw NotOffered(what: "fsAccess(program:)")
  }

  public func networkAccess(_ url: String, checksum: String?) async throws {
    throw NotOffered(what: "networkAccess(_:checksum:)")
  }

  public func download(_ path: String, checksum: String?) async throws -> URL {
    throw NotOffered(what: "download(_:checksum:)")
  }

  /// With no headers, `download(_:checksum:)`; a context that doesn't send them offers
  /// none.
  public func download(_ path: String, checksum: String?, headers: [String: String])
    async throws -> URL
  {
    guard headers.isEmpty else { throw NotOffered(what: "download(_:checksum:headers:)") }
    return try await download(path, checksum: checksum)
  }

  public func unlistedDownloads() async throws {
    throw NotOffered(what: "unlistedDownloads()")
  }

  public func mount(_ mount: JSONValue) async throws {
    throw NotOffered(what: "mount(_:)")
  }

  public func store(_ path: String, write: Bool, rebuildOnContentsChange: Bool) async throws
    -> URL
  {
    throw NotOffered(what: "store(_:write:rebuildOnContentsChange:)")
  }

  public func call(_ instruction: String, options: [CallOption], arguments: [JSONValue])
    async throws
  {
    throw NotOffered(what: "call(_:options:arguments:)")
  }

  public func signal(_ name: String, fields: [String: Schema]) async throws -> SignalHandle {
    throw NotOffered(what: "signal(_:fields:)")
  }

  public func process(ready: Bool, stop: JSONValue?) async throws {
    throw NotOffered(what: "process(ready:stop:)")
  }

  public func started(_ path: String, pid: Int32) async throws {
    throw NotOffered(what: "started(_:pid:)")
  }

  public func ready() async throws {
    throw NotOffered(what: "ready()")
  }

  public func belongsTo(_ pids: [Int32], process: Int) async throws {
    throw NotOffered(what: "belongsTo(_:process:)")
  }

  public func setAside(_ path: String) async throws {
    throw NotOffered(what: "setAside(_:)")
  }

  /// `ADD`: a file, folder or URL into the app (docs/wrapp/instructions/add.md § "ADD").
  public func add(
    _ source: String, to destination: String, checksum: String? = nil, unpack: Bool = false
  ) async throws {
    var options: [CallOption] = []
    if let checksum { options.append(CallOption("checksum", .string(checksum))) }
    if unpack { options.append(CallOption("unpack")) }
    try await call("ADD", options: options, arguments: [.string(source), .string(destination)])
  }

  /// `RUN`: a shell command (docs/wrapp/instructions/run.md § "RUN").
  public func run(_ command: String) async throws {
    try await call("RUN", options: [], arguments: [.string(command)])
  }

  /// `EDIT --ini`: settings of an `.ini`, each `<section>.<key>` to its value
  /// (docs/wrapp/instructions/edit.md § "EDIT").
  public func edit(_ target: String, ini settings: [String: String]) async throws {
    try await call(
      "EDIT",
      options: settings.keys.sorted().map { CallOption("ini", .string("\($0)=\(settings[$0]!)")) },
      arguments: [.string(target)])
  }

  /// `EDIT --plist`: keys of a property list, each `<key>[:<type>]` to its value.
  public func edit(_ target: String, plist settings: [String: String]) async throws {
    try await call(
      "EDIT",
      options: settings.keys.sorted().map {
        CallOption("plist", .string("\($0)=\(settings[$0]!)"))
      },
      arguments: [.string(target)])
  }
}
