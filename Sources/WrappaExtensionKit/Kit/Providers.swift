import Foundation

// The kit's protocols for the extension points other than an instruction, each answered
// by the same server as an instruction, a fresh value for each request
// (docs/extensions/swift-handlers.md § "Handlers for the other extension points" - unpackers, path
// schemes and command runners; editors, mount types, tools and watchables).

/// The request context, what an asking action may depend on: a request's `context`
/// (docs/extensions/protocol/actions.md § "The actions").
public struct RequestContext: Sendable {
  /// Where the steps it gives will run.
  public let usedIn: Use
  /// The stage the use is planned in, or nil at the top level and in a launch.
  public let stage: String?
  /// The folder a relative path of the Mac's is in: the use's file's.
  public let folder: URL?
  /// The states as they stand at that step, in a build's `plan` phase.
  public let states: [String: JSONValue]
  /// All of it, as sent: `platform` and `alive` too.
  public let json: JSONValue

  package init(_ json: JSONValue?) {
    let json = json ?? [:]
    self.json = json
    usedIn = json["used-in"]?.stringValue.flatMap(Use.init(rawValue:)) ?? .build
    stage = json["stage"]?.stringValue
    folder = json["folder"]?.stringValue.map { URL(fileURLWithPath: $0) }
    states = json["states"]?.objectValue ?? [:]
  }
}

// MARK: Tools

/// A module's tool: a command it offers outside any build, run unsandboxed with what the
/// person or caller gave it (docs/extensions/protocol/actions.md § "Tools").
///
/// Its options and arguments are declared as an instruction's are (`@Option`,
/// `@Argument`); with `returns`, they're its signature.
public protocol WrappaTool: WrappaHandler {
  /// Its name, as `REGISTER TOOL` writes it (`audit`).
  static var name: String { get }
  /// The schema of the value it gives back; nil for any.
  static var returns: Schema? { get }

  init()

  /// The work it does when run, returning its value.
  func run(_ tool: ToolContext) async throws -> JSONValue
}

extension WrappaTool {
  public static var returns: Schema? { nil }
}

/// What a tool's run is given besides its options and arguments.
public struct ToolContext: Sendable {
  /// The module's params, each by its name: as given, or its default.
  public let params: [String: JSONValue]
  /// A folder of its own, removed after it.
  public let temp: URL
}

// MARK: Watchables

/// A watchable: what a signal's watcher watches, sending a trigger for each thing it
/// finds until it's unwatched (docs/extensions/protocol/actions.md § "Watching").
///
/// Its arguments are declared with `@Argument`.
public protocol WrappaWatchable: WrappaHandler {
  /// Its keyword, in upper case (`PORT-OPEN`).
  static var keyword: String { get }
  /// The fields of each trigger's data.
  static var fields: [String: Schema] { get }
  /// What its watching needs, as an execute step's `needs`
  /// (docs/extensions/protocol/needs.md § "What it needs").
  static var needs: JSONValue { get }

  init()

  /// Watches, calling `watching.trigger(_:)` for each thing it finds. It's cancelled once
  /// the signal is disarmed; returning before then is waiting for that, as a watcher
  /// can't stop watching on its own.
  func watch(_ watching: Watching) async throws
}

extension WrappaWatchable {
  public static var fields: [String: Schema] { [:] }
  public static var needs: JSONValue { [:] }
}

/// A watch in progress.
public struct Watching: Sendable {
  /// Where the signal is armed: in a build or a launch.
  public let context: RequestContext
  /// The process the signal was given, `{"pid", "path"?}`, if any.
  public let process: JSONValue?
  /// A core module's watch, served in-process: what it reaches outside wrappa it reaches
  /// through this, held to its watchable's `needs` at build, as its code isn't sandboxed
  /// (docs/internals/sandbox-and-processes.md § "Core modules"). Nil in a program, whose
  /// sandbox holds it. Never the kit's public API.
  package let held: (any CoreModuleStepContext)?
  private let send: @Sendable ([String: JSONValue]) async throws -> Void

  package init(
    context: RequestContext, process: JSONValue?, held: (any CoreModuleStepContext)? = nil,
    send: @escaping @Sendable ([String: JSONValue]) async throws -> Void
  ) {
    self.context = context
    self.process = process
    self.held = held
    self.send = send
  }

  /// Sends one thing it found, its data an object of its fields, once wrappa has it.
  public func trigger(_ data: [String: JSONValue]) async throws {
    try Task.checkCancellation()
    try await send(data)
  }
}

// MARK: Mount types

/// A mount type: its settings, declared as options are (`@Option`), and the steps that
/// place and remove a mount (docs/extensions/protocol/actions.md § "Mount types").
public protocol WrappaMountType: WrappaHandler {
  /// Its name, as `REGISTER MOUNT-TYPE` writes it (`drive`).
  static var name: String { get }
  /// Where it can be used.
  static var usableIn: Set<Use> { get }
  /// Whether its target may exist, which its `place` sets aside
  /// (`step.setAside(_:)`).
  static var replacesTarget: Bool { get }

  init()

  /// Every path in the tree its steps change.
  var writes: [String] { get }

  /// The steps that place a mount.
  func place(_ step: any StepContext) async throws
  /// The steps that remove it.
  func remove(_ step: any StepContext) async throws
}

extension WrappaMountType {
  public static var usableIn: Set<Use> { [.build, .launch] }
  public static var replacesTarget: Bool { false }
  public var writes: [String] { [] }
}

// MARK: Editors

/// An editor: `EDIT` given its options (docs/extensions/extension-points.md
/// § "REGISTER EDITOR").
public protocol WrappaEditor: WrappaHandler {
  init()

  /// The steps that edit the target.
  func body(_ step: any StepContext, editing edit: EditorUse) async throws
}

/// One `EDIT` an editor is given.
public struct EditorUse: Sendable {
  /// The file to edit: a path in the app.
  public let target: String
  /// Its options, in the order written.
  public let options: [CallOption]
  /// Whether it's made when it isn't there.
  public let create: Bool
  public let context: RequestContext
}

// MARK: Unpackers

/// An unpacker: which archives are its own, and the steps that unpack one
/// (docs/extensions/extension-points.md § "REGISTER UNPACKER").
public protocol WrappaUnpacker: WrappaHandler {
  init()

  /// Whether an archive is its own, when it's registered without `--extension` or
  /// `--magic`.
  static func matches(_ file: URL, name: String) async throws -> Bool

  /// The steps that unpack it.
  func body(_ step: any StepContext, unpacking: Unpacking) async throws
}

extension WrappaUnpacker {
  public static func matches(_ file: URL, name: String) async throws -> Bool { false }
}

/// One archive an unpacker is given.
public struct Unpacking: Sendable {
  /// The archive, a file of the Mac's.
  public let source: String
  /// Where it's unpacked to: a path in the app.
  public let destination: String
  public let context: RequestContext
}

// MARK: Path schemes

/// A path scheme: what its paths resolve to, and how one that's its own is downloaded
/// (docs/extensions/protocol/actions.md § "Resolving").
public protocol WrappaPathScheme: WrappaHandler {
  /// Its name, as `REGISTER PATH-SCHEME` writes it (`wine`).
  static var name: String { get }

  init()

  /// What a path resolves to.
  func resolve(_ path: String, use: PathUse, context: RequestContext) async throws
    -> PathResolution

  /// Downloads a path it resolved as its own, writing a file or folder of its own in
  /// `temp`, and returns it. Its needs and calls are declared as a body's are: when it's
  /// resolved, they're recorded and the work is skipped.
  func download(_ path: String, into temp: URL, _ step: any StepContext) async throws -> URL
}

extension WrappaPathScheme {
  public func download(_ path: String, into temp: URL, _ step: any StepContext) async throws
    -> URL
  {
    throw Refusal("\(Self.name) downloads nothing")
  }
}

/// Where a path is used (docs/extensions/protocol/actions.md § "Resolving").
public enum PathUse: String, Sendable, Hashable {
  /// A path in the app, written to, read in place or started.
  case app
  /// Where something is read from, outside the step's tree.
  case source
}

/// What a path scheme resolves a path to.
public enum PathResolution: Sendable, Hashable {
  /// Not its own: another scheme may claim it.
  case notMine
  /// A path, as if written where the original was.
  case path(String)
  /// Its own to download, with `download(_:into:_:)`: for a source only.
  case download
}

// MARK: Command runners

/// A command runner: which `RUN` commands are its own, and the steps that run one
/// (docs/extensions/protocol/actions.md § "Running a command").
public protocol WrappaCommandRunner: WrappaHandler {
  init()

  /// What a command is to it: the whole of it, text, or a list of text and
  /// `{"unknown": …}` parts for a launch's command reading a value only it knows.
  func resolve(_ command: JSONValue, context: RequestContext) async throws -> CommandResolution

  /// The steps that run a command it handles.
  func body(_ step: any StepContext, running run: CommandUse) async throws

  /// Stops a started process from the step's `stop` input and its pid, returning once
  /// it has ended (docs/extensions/protocol/actions.md § "Stopping a started process").
  func stop(_ input: JSONValue, pid: Int32) async throws
}

extension WrappaCommandRunner {
  public func stop(_ input: JSONValue, pid: Int32) async throws {
    throw Refusal("this command runner stops nothing")
  }
}

/// What a command runner's `resolve` answers.
public enum CommandResolution: Sendable, Hashable {
  /// Not its own: the next runner is asked.
  case notMine
  /// A rewritten command, run by the same `RUN`, asked about again from the newest runner.
  case rewrite(JSONValue)
  /// Its own: its `body` gives the steps.
  case handle
}

/// One command a runner handles.
public struct CommandUse: Sendable {
  public let command: JSONValue
  /// The `RUN`'s or `START`'s options wrappa doesn't handle, in order.
  public let options: [CallOption]
  /// `{"started-by", "as"?}` for a command run as a process; its one execute step is the
  /// process (`step.process(ready:stop:)`).
  public let process: JSONValue?
  public let context: RequestContext
  /// In its work at build, the seconds a `RUN`'s `--timeout` left its step when the work
  /// was asked (`time-left`); nil without one, and when it's planned
  /// (docs/extensions/protocol/actions.md § "Running a command" - time-left).
  public var timeLeft: TimeInterval?
}

/// Its options as a use's `options` hold them.
func callOptions(_ json: JSONValue?) -> [CallOption] {
  (json?.arrayValue ?? []).compactMap { option in
    option["name"]?.stringValue.map { CallOption($0, option["value"]) }
  }
}
