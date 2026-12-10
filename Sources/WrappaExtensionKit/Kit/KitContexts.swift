import Foundation

/// What a body is given when it's asked to `describe` a use, in `lint` or `plan`: each
/// instruction and need recorded, not made, and `step.work` skipped
/// (docs/extensions/executable-handlers.md § "WrappaExtensionKit").
///
/// The instructions before the first `step.work` become instruction steps; from it on,
/// everything is one execute step, and its instructions are its calls. One with no
/// `step.work` is expanded.
final class KitRecordingContext: StepContext, @unchecked Sendable {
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

  init(phase: Phase, usedIn: Use, folder: URL?) {
    self.phase = phase
    self.usedIn = usedIn
    self.folder = folder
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
    let schema: JSONValue = [
      "type": "object", "properties": .object(fields.mapValues(\.json)),
    ]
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

  /// The steps, as `describe` answers in `plan`, the execute step's input given.
  func answer(input: JSONValue) -> [String: JSONValue] {
    lock.withLock {
      var answer: [String: JSONValue] = [:]
      var all = steps
      if let workLabel {
        var needsJSON = needs.mapValues { JSONValue.array($0) }
        if unlisted { needsJSON["unlisted-downloads"] = true }
        all.append([
          "execute": input, "label": .string(workLabel), "needs": .object(needsJSON),
          "calls": .array(calls),
        ])
      }
      answer["steps"] = .array(all)
      if !signals.isEmpty { answer["signals"] = .object(signals) }
      return answer
    }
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
final class KitWorkContext: StepContext, @unchecked Sendable {
  let phase: Phase
  let usedIn: Use
  let folder: URL?
  private let treeFolder: URL
  /// The step's needs as checked: `granted`.
  private let granted: JSONValue
  private let peer: any HandlerPeer
  private let lock = NSLock()
  private var working = false

  init(
    phase: Phase, usedIn: Use, folder: URL?, tree: URL, granted: JSONValue,
    peer: any HandlerPeer
  ) {
    self.phase = phase
    self.usedIn = usedIn
    self.folder = folder
    self.treeFolder = tree
    self.granted = granted
    self.peer = peer
  }

  func tree() throws -> URL { treeFolder }

  func fsAccess(_ path: String, checksum: String?) async throws -> URL {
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
    for case .object(let store) in granted["stores"]?.arrayValue ?? []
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
      executable, arguments: arguments, environment: environment, in: treeFolder)
  }

  func refuse(_ message: String) -> any Error { Refusal(message) }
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
