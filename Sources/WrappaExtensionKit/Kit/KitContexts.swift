import Foundation

/// What a body is given when it's asked to `describe` a use, in `lint` or `plan`: each
/// instruction and need recorded, not made, and `step.work` skipped
/// (docs/extensions/executable-handlers.md § "WrappaExtensionKit").
///
/// The instructions before the first `step.work` become instruction steps; from it on,
/// everything is one execute step, and its instructions are its calls. One with no
/// `step.work` is expanded.
final class KitRecordingContext: CorePlanContext, @unchecked Sendable {
  let phase: Phase
  let usedIn: Use
  /// The folder a relative path of the Mac's is in: `context.folder`.
  let folder: URL?
  private let lock = NSLock()
  private var steps: [JSONValue] = []
  private var workLabel: String?
  private var calls: [JSONValue] = []
  private var needs: [String: [JSONValue]] = [:]
  private var unlisted = false
  private var signals: [String: JSONValue] = [:]
  /// For a use given `process`: its execute step is the process.
  private let isProcess: Bool
  private var sendsReady = false
  private var stopInput: JSONValue?
  /// `context.states`, in `plan`.
  let states: [String: JSONValue]
  private var sets: [String: JSONValue] = [:]
  /// The request's whole `context`, as sent: a core module's body reads it.
  let requestContext: JSONValue
  /// What a core module's work would be given as its environment.
  let environment: [String: String]
  /// What a core module's body carries into its execute step's input, under `carried`.
  private var carried: [String: JSONValue] = [:]

  init(
    phase: Phase, usedIn: Use, folder: URL?, isProcess: Bool = false,
    states: [String: JSONValue] = [:], context: JSONValue = [:],
    environment: [String: String] = [:]
  ) {
    self.phase = phase
    self.usedIn = usedIn
    self.folder = folder
    self.isProcess = isProcess
    self.states = phase == .plan ? states : [:]
    self.requestContext = context
    self.environment = environment
  }

  func carry(_ key: String, _ value: JSONValue) {
    lock.withLock { carried[key] = value }
  }

  func set(_ state: String, to value: JSONValue) async throws {
    try Task.checkCancellation()
    lock.withLock { sets[state] = value }
  }

  func tree() throws -> URL {
    throw Refusal("the tree is read only in the work, which isn't done when it's planned")
  }

  func fsAccess(_ path: String, checksum: String?) async throws -> URL {
    try record("fs-access", Self.object(["path": .string(path)], checksum: checksum))
    return resolved(path)
  }

  func fsAccess(program: String) async throws {
    try record("fs-access", ["program": .string(program)])
  }

  func networkAccess(_ url: String, checksum: String?) async throws {
    try record("network-access", Self.object(["url": .string(url)], checksum: checksum))
  }

  func download(_ path: String, checksum: String?) async throws -> URL {
    try record("downloads", Self.object(["path": .string(path)], checksum: checksum))
    // Never read when planned: the work that reads it is skipped.
    return URL(fileURLWithPath: "/wrappa-downloaded-when-built")
      .appending(path: URL(string: path)?.lastPathComponent ?? "download")
  }

  func unlistedDownloads() async throws {
    try Task.checkCancellation()
    lock.withLock { unlisted = true }
  }

  func mount(_ mount: JSONValue) async throws {
    try record("mounts", mount)
  }

  func store(_ path: String, write: Bool, rebuildOnContentsChange: Bool) async throws -> URL {
    var need: [String: JSONValue] = ["path": .string(path)]
    if write { need["write"] = true }
    if !rebuildOnContentsChange { need["rebuild-on-contents-change"] = false }
    try record("stores", .object(need))
    return URL(fileURLWithPath: "/wrappa-store-when-built")
  }

  func call(_ instruction: String, options: [CallOption], arguments: [JSONValue]) async throws {
    try Task.checkCancellation()
    let call: JSONValue = [
      "instruction": .string(instruction), "options": .array(options.map(\.json)),
      "arguments": .array(arguments),
    ]
    lock.withLock {
      if workLabel == nil { steps.append(call) } else { calls.append(call) }
    }
  }

  func signal(_ name: String, fields: [String: Schema]) async throws -> SignalHandle {
    try Task.checkCancellation()
    let schema = Schema(json: [
      "type": "object", "properties": .object(fields.mapValues(\.json)),
    ]).hoistingDefs().json
    lock.withLock { signals[name] = schema }
    return SignalHandle(name: name) { _ in
      throw Refusal("a signal is triggered only by the work, which isn't done when it's planned")
    }
  }

  func work(_ label: String, _ body: @Sendable () async throws -> Void) async throws {
    try Task.checkCancellation()
    lock.withLock { if workLabel == nil { workLabel = label } }
  }

  func runProgram(_ executable: String, arguments: [String], environment: [String: String])
    async throws -> Int32
  {
    throw Refusal("a program is run only by the work, which isn't done when it's planned")
  }

  func refuse(_ message: String) -> any Error { Refusal(message) }

  func process(ready: Bool, stop: JSONValue?) async throws {
    try Task.checkCancellation()
    lock.withLock {
      sendsReady = ready
      stopInput = stop
    }
  }

  func started(_ path: String, pid: Int32) async throws { throw Self.onlyFromTheWork("started") }
  func ready() async throws { throw Self.onlyFromTheWork("ready") }
  func belongsTo(_ pids: [Int32], process: Int) async throws {
    throw Self.onlyFromTheWork("belongs-to")
  }
  func setAside(_ path: String) async throws { throw Self.onlyFromTheWork("set-aside") }

  private static func onlyFromTheWork(_ what: String) -> Refusal {
    Refusal("\(what) is sent only by the work, which isn't done when it's planned")
  }

  /// The steps, as `describe` answers in `plan`, the execute step's input given.
  func answer(input: JSONValue) -> [String: JSONValue] {
    var answer: [String: JSONValue] = ["steps": .array(steps(input: input))]
    lock.withLock {
      if !signals.isEmpty { answer["signals"] = .object(signals) }
      if !sets.isEmpty { answer["sets"] = .object(sets) }
    }
    return answer
  }

  /// The steps recorded: the instruction steps before the first work, then one execute
  /// step, its input given, if there was work.
  func steps(input: JSONValue) -> [JSONValue] {
    lock.withLock {
      var all = steps
      if let workLabel {
        var input = input
        if !carried.isEmpty, case .object(var object) = input {
          object["carried"] = .object(carried)
          input = .object(object)
        }
        var step: [String: JSONValue] = [
          "execute": input, "label": .string(workLabel), "needs": needsJSON,
          "calls": .array(calls),
        ]
        if isProcess {
          step["process"] = true
          if sendsReady { step["ready"] = true }
          if let stopInput { step["stop"] = stopInput }
        }
        all.append(.object(step))
      }
      return all
    }
  }

  /// What a path scheme's download declared, as `resolve` answers for a path that's its
  /// own: its needs, and every instruction it records as a call, as a download has no
  /// steps of its own (docs/extensions/extension-protocol.md § "Resolving").
  func download() -> (needs: JSONValue, calls: [JSONValue]) {
    lock.withLock { (needsJSON, steps + calls) }
  }

  /// The needs recorded, as an execute step's; read with the lock held.
  private var needsJSON: JSONValue {
    var json = needs.mapValues { JSONValue.array($0) }
    if unlisted { json["unlisted-downloads"] = true }
    return .object(json)
  }

  private func record(_ need: String, _ value: JSONValue) throws {
    try Task.checkCancellation()
    lock.withLock { needs[need, default: []].append(value) }
  }

  /// A path of the Mac's, relative in the use's folder.
  func resolved(_ path: String) -> URL {
    if path.hasPrefix("/") || folder == nil { return URL(fileURLWithPath: path) }
    return folder!.appending(path: path)
  }

  static func object(_ object: [String: JSONValue], checksum: String?) -> JSONValue {
    var object = object
    if let checksum { object["checksum"] = .string(checksum) }
    return .object(object)
  }
}

/// What a body is given when its execute step runs, in `build` or `launch`: it's run
/// from the first `step.work`, the work done, its calls, downloads and triggers sent to
/// wrappa as requests (docs/extensions/executable-handlers.md § "WrappaExtensionKit").
class KitWorkContext: StepContext, @unchecked Sendable {
  let phase: Phase
  let usedIn: Use
  let folder: URL?
  /// None for a path scheme's download, which is given only `temp`.
  private let treeFolder: URL?
  /// The step's needs as checked: `granted`.
  let grantedNeeds: JSONValue
  private let peer: any HandlerPeer
  private let lock = NSLock()
  private var working = false
  /// What its body carried from when it was planned: its execute input's `carried`.
  var carried: [String: JSONValue] = [:]

  init(
    phase: Phase, usedIn: Use, folder: URL?, tree: URL?, granted: JSONValue,
    peer: any HandlerPeer
  ) {
    self.phase = phase
    self.usedIn = usedIn
    self.folder = folder
    self.treeFolder = tree
    self.grantedNeeds = granted
    self.peer = peer
  }

  /// A work context for a request's work: a core module's, held to its needs by code,
  /// when the peer is wrappa's own in-process one; a plain one otherwise.
  /// docs/isolation.md § "Executable handlers' sandbox".
  static func make(
    phase: Phase, usedIn: Use, folder: URL?, tree: URL?, granted: JSONValue,
    peer: any HandlerPeer
  ) -> KitWorkContext {
    if let hosting = peer as? any HostingPeer {
      return HeldWorkContext(
        phase: phase, usedIn: usedIn, folder: folder, tree: tree, granted: granted, peer: peer,
        host: hosting.host)
    }
    return KitWorkContext(
      phase: phase, usedIn: usedIn, folder: folder, tree: tree, granted: granted, peer: peer)
  }

  func tree() throws -> URL {
    guard let treeFolder else { throw Refusal("a download is given no tree, only temp") }
    return treeFolder
  }

  func fsAccess(_ path: String, checksum: String?) async throws -> URL {
    resolved(path)
  }

  /// A path of the Mac's, relative in the use's folder.
  func resolved(_ path: String) -> URL {
    if path.hasPrefix("/") || folder == nil { return URL(fileURLWithPath: path) }
    return folder!.appending(path: path)
  }

  func fsAccess(program: String) async throws {}
  func networkAccess(_ url: String, checksum: String?) async throws {}
  func unlistedDownloads() async throws {}
  func mount(_ mount: JSONValue) async throws {}

  func download(_ path: String, checksum: String?) async throws -> URL {
    var properties: [String: JSONValue] = ["path": .string(path)]
    if let checksum { properties["checksum"] = .string(checksum) }
    let answer = try await peer.request("download", properties)
    guard case .string(let file)? = answer["path"] else {
      throw Refusal("wrappa answered the download of \(path) with no path")
    }
    return URL(fileURLWithPath: file)
  }

  func store(_ path: String, write: Bool, rebuildOnContentsChange: Bool) async throws -> URL {
    for case .object(let store) in grantedNeeds["stores"]?.arrayValue ?? []
    where store["path"]?.stringValue == path {
      if case .string(let folder)? = store["folder"] { return URL(fileURLWithPath: folder) }
    }
    throw Refusal("wrappa granted no folder for the store \(path)")
  }

  func call(_ instruction: String, options: [CallOption], arguments: [JSONValue]) async throws {
    // Before the first `step.work`, an instruction step: planned and run by wrappa already.
    guard lock.withLock({ working }) else { return }
    let answer = try await peer.request(
      "call",
      [
        "instruction": .string(instruction), "options": .array(options.map(\.json)),
        "arguments": .array(arguments),
      ])
    if answer["ok"] == false || answer["error"] != nil {
      throw Refusal(
        "\(instruction) failed: \(answer["error"]?.stringValue ?? answer["error"]?.jsonText ?? "")")
    }
  }

  func signal(_ name: String, fields: [String: Schema]) async throws -> SignalHandle {
    SignalHandle(name: name) { [peer] data in
      _ = try await peer.request("trigger", ["signal": .string(name), "data": .object(data)])
    }
  }

  func work(_ label: String, _ body: @Sendable () async throws -> Void) async throws {
    lock.withLock { working = true }
    try await body()
  }

  func runProgram(_ executable: String, arguments: [String], environment: [String: String])
    async throws -> Int32
  {
    try await ChildProgram.run(
      executable, arguments: arguments, environment: environment,
      in: treeFolder ?? FileManager.default.temporaryDirectory)
  }

  func refuse(_ message: String) -> any Error { Refusal(message) }

  /// Declared when it's planned: nothing more when it's built.
  func process(ready: Bool, stop: JSONValue?) async throws {}

  func started(_ path: String, pid: Int32) async throws {
    _ = try await peer.request("started", ["path": .string(path), "pid": .number(Double(pid))])
  }

  func ready() async throws {
    _ = try await peer.request("ready", [:])
  }

  func belongsTo(_ pids: [Int32], process: Int) async throws {
    _ = try await peer.request(
      "belongs-to",
      ["pids": .array(pids.map { .number(Double($0)) }), "process": .number(Double(process))])
  }

  func setAside(_ path: String) async throws {
    _ = try await peer.request("set-aside", ["path": .string(path)])
  }
}

/// A program the work starts, in its own sandbox (the handler's), inheriting its output.
enum ChildProgram {
  static func run(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL
  ) async throws -> Int32 {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addinherit_np(&actions, 1)
    posix_spawn_file_actions_addinherit_np(&actions, 2)
    posix_spawn_file_actions_addchdir_np(&actions, folder.path(percentEncoded: false))
    // Only standard input, output and error reach it (not descriptor 3, nor anything
    // else the handler has open), with signals at their defaults and none blocked.
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    var everySignal = sigset_t()
    sigfillset(&everySignal)
    var noSignal = sigset_t()
    sigemptyset(&noSignal)
    posix_spawnattr_setsigdefault(&attributes, &everySignal)
    posix_spawnattr_setsigmask(&attributes, &noSignal)
    posix_spawnattr_setflags(
      &attributes,
      Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
    let argv = ([executable] + arguments).map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      argv.forEach { free($0) }
      envp.forEach { free($0) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
    guard result == 0 else {
      throw Refusal("couldn't start \(executable): \(String(cString: strerror(result)))")
    }
    let child = pid
    return await withCheckedContinuation { continuation in
      Thread.detachNewThread {
        var status: Int32 = 0
        while waitpid(child, &status, 0) == -1 && errno == EINTR {}
        let signal = status & 0x7f
        continuation.resume(returning: signal == 0 ? (status >> 8) & 0xff : 128 + signal)
      }
    }
  }
}
