import Foundation

/// A code instruction: one function that runs when it's planned and when it's built, so
/// what's declared and what's done can't drift apart
/// (docs/extensions/swift-handlers.md § "Writing a handler in Swift").
///
/// Its options and arguments are declared as properties (`@Option`, `@Argument`); with
/// `usableIn`, they're its signature. A fresh value is made for each use.
public protocol WrappaInstruction: WrappaHandler {
  /// The instruction's keyword, in upper case (`ADD`, `INSTALL-FONTS`).
  static var keyword: String { get }
  /// Where it may be used: build, launch or both.
  static var usableIn: Set<Use> { get }
  /// The kind of handle a use makes, which the line names with `AS <name>`
  /// (`RUN --detach … AS server`), or nil when it makes none.
  static var returns: Schema? { get }
  /// The events its work may trigger, which a use hears with an `ON` in its `WITH`
  /// (docs/wrapp/variables-and-signals.md § "Events of a statement's own").
  static var events: [InstructionEvent] { get }

  init()

  /// What the instruction does. When it's planned, the needs it declares are recorded
  /// and `step.work` is skipped; when it's built, the work is done.
  func body(_ step: any StepContext) async throws
}

extension WrappaInstruction {
  public static var usableIn: Set<Use> { [.build, .launch] }
  public static var returns: Schema? { nil }
  public static var events: [InstructionEvent] { [] }
}

/// An event a code instruction's work may trigger: its name, in upper case, and the fields
/// of its data, which an `ON <name>` reads as `${event.<field>}`
/// (docs/extensions/protocol/actions.md § "Signatures").
public struct InstructionEvent: Sendable {
  public var name: String
  public var fields: [String: Schema]

  public init(_ name: String, fields: [String: Schema] = [:]) {
    self.name = name
    self.fields = fields
  }

  /// Its data's schema: an object with a property for each field.
  var schema: JSONValue {
    Schema(json: ["type": "object", "properties": .object(fields.mapValues(\.json))])
      .hoistingDefs().json
  }
}

/// What wrappa is doing when it asks an instruction (docs/execution-model.md § "The phases").
public enum Phase: String, Sendable, Hashable {
  case lint, plan, build, launch
}

/// What an instruction's body is given: where it's used, and how it declares what it
/// needs and does its work.
public protocol StepContext: Sendable {
  /// The phase it's asked in.
  var phase: Phase { get }
  /// Where the use is: in a build or a launch.
  var usedIn: Use { get }

  /// The tree's `Contents/` folder, while it's built. Reading it when planned is an
  /// error: the tree doesn't exist yet.
  func tree() throws -> URL

  /// Declares reading a path of the Mac's: relative in the `.wap` file's folder, absolute,
  /// or pinned by a checksum (`sha256:<hex>`). Returns it resolved. When planned, a path
  /// nothing allows fails the plan; when built, it's checked again as it's read
  /// (docs/isolation.md § "Paths outside the app").
  func fsAccess(_ path: String, checksum: String?) async throws -> URL

  /// Declares running a program of the Mac's, by path or by name on the search path:
  /// the program, its interpreter, their installations and the libraries they load
  /// (docs/extensions/protocol/needs.md § "What it needs" - `fs-access`).
  func fsAccess(program: String) async throws

  /// Declares a URL the work will request itself, pinned by a checksum or not. Its
  /// process has the whole network once it declares one, as the sandbox can't allow one
  /// host and refuse another (docs/extensions/executable-handlers.md § "What it may reach").
  func networkAccess(_ url: String, checksum: String?) async throws

  /// Declares a path wrappa will download for the work, in any scheme that downloads,
  /// and gives the file once it's downloaded: when built, it's asked for there and then
  /// (docs/extensions/protocol/needs.md § "`download`: getting a file").
  func download(_ path: String, checksum: String?) async throws -> URL

  /// Declares an `http` or `https` URL wrappa will download for the work, as
  /// `download(_:checksum:)` does, each request for it sent `headers`, but a redirect to
  /// another origin; none, the same as `download(_:checksum:)`
  /// (docs/extensions/protocol/needs.md § "A download's headers").
  func download(_ path: String, checksum: String?, headers: [String: String]) async throws
    -> URL

  /// Declares that the work may ask for downloads it can't list when planned: a build's
  /// only (docs/extensions/protocol/needs.md § "What it needs").
  func unlistedDownloads() async throws

  /// Declares a mount placed in the tree before the work and removed after, as a
  /// `MOUNT` in a `RUN`'s `WITH` is: `{"type": "store" | "bind" | "fetch", …}`.
  func mount(_ mount: JSONValue) async throws

  /// Declares a store the work reaches by its folder, `store://<name>`, and gives the
  /// folder when built (docs/extensions/protocol/needs.md § "What it needs").
  func store(_ path: String, write: Bool, rebuildOnContentsChange: Bool) async throws -> URL

  /// An instruction: before the first `work`, an instruction step wrappa plans as if
  /// written in the `.wap` file; from it on, a call the work makes, run by wrappa
  /// (docs/extensions/swift-handlers.md § "When it's planned, built and linted").
  func call(_ instruction: String, options: [CallOption], arguments: [JSONValue]) async throws

  /// From the work: triggers one of the instruction's `events`, with its data, an object
  /// of its fields, once wrappa has it
  /// (docs/extensions/protocol/needs.md § "`trigger`: an instruction's event").
  func trigger(_ event: String, _ data: [String: JSONValue]) async throws

  /// The step's work: skipped when planned, done when built.
  func work(_ label: String, _ body: @Sendable () async throws -> Void) async throws

  /// Starts a program in the step's sandbox, the one its needs make, starting in the
  /// tree's `Contents/`, and waits for it. Only from the work. Returns its exit status;
  /// its output is the step's.
  func runProgram(_ executable: String, arguments: [String], environment: [String: String])
    async throws -> Int32

  /// An error refusing the use, with a message for the person.
  func refuse(_ message: String) -> any Error

  /// For a use run as a process, whose execute step is the process: whether its work
  /// sends `ready()`, and the input a command runner's `stop` is sent to stop it
  /// (docs/extensions/protocol/actions.md § "Statements" - `process`, `ready`, `stop`).
  /// Recorded when it's planned; nothing when it's built.
  func process(ready: Bool, stop: JSONValue?) async throws

  /// From the work of a step that's a process: the program it started, by its path on
  /// this Mac and its pid
  /// (docs/extensions/protocol/needs.md § "`started`: the process's program").
  func started(_ path: String, pid: Int32) async throws

  /// From the work of a `RUN --detach`'s step that declared `ready`: the process is ready
  /// (docs/extensions/protocol/needs.md § "`ready`: the process is ready").
  func ready() async throws

  /// From a command runner's work for a `RUN`: programs its command started that serve
  /// a started process, by its position among `context.alive`'s processes
  /// (docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs").
  func belongsTo(_ pids: [Int32], process: Int) async throws

  /// From a mount type's `place` work, for a type that replaces its target: moves
  /// what's at the path aside until the mount is removed
  /// (docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside").
  func setAside(_ path: String) async throws

  /// The variables as they stand at the use, by the names its handler gives them, when it's
  /// planned (`context.vars`); empty when it's linted or built
  /// (docs/extensions/swift-handlers.md § "Variables").
  var vars: [String: JSONValue] { get }

  /// Sets a variable when the use is planned, as if a `SET` were written after its steps,
  /// answered as `sets`; refused outside the plan
  /// (docs/extensions/executable-handlers.md § "When the build is planned").
  func set(_ variable: String, to value: JSONValue) async throws
}

extension StepContext {
  public var vars: [String: JSONValue] { [:] }

  public func set(_ variable: String, to value: JSONValue) async throws {
    throw Refusal("a variable is set only when the use is planned, not when it's \(phase.rawValue)")
  }
}

/// What wrappa's own instructions may also do, which a third party's can't.
package protocol CoreStepContext: StepContext {
  /// Declares reaching the network: the whole of it, as the sandbox can't allow one host
  /// and refuse another (docs/isolation.md § "Programs' own requests"): `RUN`'s
  /// `--network=default`.
  func networkAccess() async throws
  /// Records what an `APP` says of the app (docs/wrapp/instructions/app.md § "APP").
  func recordApp(_ record: AppRecord) async throws
  /// Fails the use with a check of its own (docs/cli.md § "Check ids"): a problem with
  /// the line when planned, a refusal when built.
  func problem(_ check: String, _ message: String) -> any Error
  /// The step's temporary folder, its `HOME` and `TMPDIR`, removed after it.
  func temporaryFolder() throws -> URL
  /// Another stage's tree, its `Contents/` folder, built before the step that reads it
  /// (docs/wrapp/paths.md § "`stage://`"), by its name as the plan writes it.
  func stageContents(_ stage: String) throws -> URL
  /// Declares requesting a URL, as wrappa does for a download: one pinned by a checksum
  /// needs no allowing; another must be allowed, or the plan fails
  /// (docs/isolation.md § "Requests wrappa makes").
  func requestAccess(_ url: String, pinned: Bool) async throws
  /// Downloads a URL, or one of its mirrors, in order, into the step's temporary folder
  /// under `name`, and returns the file. A pinned one is looked for in the download cache
  /// first and kept there (docs/building/what-builds-keep.md § "The download cache"). Each request
  /// for the URL itself, but one redirected to another origin, is sent `headers`, a
  /// declared download's (docs/extensions/protocol/needs.md § "A download's headers").
  /// Only from the work.
  func download(
    _ url: String, checksum: String?, mirrors: [String], name: String,
    headers: [String: String]
  ) async throws -> URL
  /// Declares the programs a step uses, as written: its command's first word and each
  /// `--uses` (docs/isolation.md § "Which programs"). When planned, each is resolved, and
  /// one that isn't found fails the plan; when built, each is allowed in the step's
  /// sandbox. Returns the step's `PATH`, its folders (docs/isolation.md § "The search path").
  func usePrograms(_ names: [String]) async throws -> [String]
  /// Runs a program as `runProgram` does, ending it, and all it started, once it has run
  /// for `timeout` seconds, which fails the step
  /// (docs/wrapp/processes-and-mounts.md § "Ending a process early"). Only from the work.
  func runProgram(
    _ executable: String, arguments: [String], environment: [String: String], timeout: Double?
  ) async throws -> Int32
  /// Starts a process that runs beside the steps after it, in a sandbox of its own, ready
  /// once started, named by the line's `AS`, if it has one
  /// (docs/wrapp/instructions/run.md § "`RUN --detach`"). It's ended, which fails the
  /// build, once it has run for `timeout` seconds. `mounts`, placed for it, are removed
  /// once it has ended, or can't be started. Only from the work.
  func startProcess(
    _ executable: String, arguments: [String], environment: [String: String],
    timeout: Double?, mounts: [PlacedMount]
  ) async throws
  /// Stops a started process by its name, and waits until it and what it started have
  /// ended; how it ended fails nothing (docs/wrapp/instructions/stop.md § "STOP"). Only
  /// from the work.
  func stopProcess(_ name: String) async throws
  /// Waits for a started process to end by itself, and returns its exit status
  /// (docs/wrapp/instructions/wait.md § "WAIT"). Only from the work.
  func waitForProcess(_ name: String) async throws -> Int32
  /// Declares what a mount needs: a `bind` source's read, a `fetch`'s request; a store's
  /// is the planner's (docs/wrapp/instructions/run.md § "RUN").
  func checkMount(_ mount: MountSpec) async throws
  /// Places a `RUN`'s mounts in the tree, in order, before its command; returns them, to
  /// be removed after it, whatever happens. Only from the work.
  func placeMounts(_ mounts: [MountSpec]) async throws -> [PlacedMount]
  /// Removes what `placeMounts` placed, newest first.
  func removeMounts(_ mounts: [PlacedMount]) async
  /// Places a `MOUNT`'s mount until its `UNMOUNT` or its stage's end, under the line's
  /// `AS` name (docs/wrapp/instructions/mount.md § "MOUNT"). Only from the work.
  func keepMount(_ mount: MountSpec) async throws
  /// Removes a `MOUNT`'s mount by its name (docs/wrapp/instructions/unmount.md § "UNMOUNT").
  func unmount(_ name: String) async throws
  /// A file or folder in a store, `store://<store>/<path>`, for `ADD` to read, with the
  /// store's lock held for the step (docs/wrapp/paths.md § "`store://`"). Only from
  /// the work.
  func storeFile(_ store: String, path: String) async throws -> URL
  /// Whether a registered path scheme's handler downloads a path or URL the step reads.
  func downloadedByHandler(_ url: String) async -> Bool
  /// One level of `ADD --unpack`, or a `fetch` mount's `unpack=` (`mount`, its URL),
  /// unpacked by the registered unpacker that handles it.
  func unpackWithHandler(
    _ archive: URL, level: Int, path: String?, temporary: URL, mount: String?
  ) async throws -> UnpackedByHandler?
  /// How long unpacking what `ADD` downloaded took, in seconds, for its download's report
  /// (docs/formats/events.md § "The builder's events" - download-finished's unpacked).
  func unpacked(seconds: Double) async
}

extension CoreStepContext {
  /// A download sent no headers of its own.
  package func download(_ url: String, checksum: String?, mirrors: [String], name: String)
    async throws -> URL
  {
    try await download(url, checksum: checksum, mirrors: mirrors, name: name, headers: [:])
  }

  /// Whether a registered path scheme's handler downloads a path or URL the step reads,
  /// rather than wrappa (docs/extensions/extension-points.md § "Downloading").
  package func downloadedByHandler(_ url: String) async -> Bool { false }

  /// Unpacks one level of `ADD --unpack` with the registered unpacker that handles it, if
  /// one does: the file or folder it unpacked to, or ``UnpackedByHandler/intoDestination``
  /// for the last, whole level, which it unpacked into the step's destination itself; nil
  /// for wrappa's own (docs/extensions/extension-points.md § "REGISTER UNPACKER").
  package func unpackWithHandler(
    _ archive: URL, level: Int, path: String?, temporary: URL, mount: String?
  ) async throws -> UnpackedByHandler? { nil }

  /// How long unpacking took: nothing to report it to.
  package func unpacked(seconds: Double) async {}
}

/// What a registered unpacker did with a level.
package enum UnpackedByHandler: Sendable {
  /// It unpacked the archive into a folder, from which the level's file, or all of it, is
  /// taken.
  case at(URL)
  /// It unpacked all of it into the step's destination, which needs nothing more.
  case intoDestination
}

/// A mount placed in the tree, for removing it.
package struct PlacedMount: Sendable, Hashable {
  package var id: Int

  package init(id: Int) { self.id = id }
}

/// What one `APP` says of the app: each value it gives, `nil` where it gives none.
package struct AppRecord: Sendable, Hashable {
  package var defaultID: String?
  package var name: String?
  package var icon: String?
  package var iconChecksum: String?
  package var entitlements: [String]
  package var executable: String?
  package var stores: [String]

  package init(
    defaultID: String? = nil, name: String? = nil, icon: String? = nil,
    iconChecksum: String? = nil, entitlements: [String] = [], executable: String? = nil,
    stores: [String] = []
  ) {
    self.defaultID = defaultID
    self.name = name
    self.icon = icon
    self.iconChecksum = iconChecksum
    self.entitlements = entitlements
    self.executable = executable
    self.stores = stores
  }
}

/// An instruction refused by its body: the use can't be done as written.
public struct Refusal: Error, Sendable, CustomStringConvertible {
  public var message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
}
