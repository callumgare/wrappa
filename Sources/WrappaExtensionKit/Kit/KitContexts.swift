import Foundation

/// What a body is given when it's asked to `describe` a use, in `lint` or `plan`: each
/// instruction and need recorded, not made, and `step.work` skipped
/// (docs/extensions/swift-handlers.md § "When it's planned, built and linted").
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
  /// What a core module's body warns of, answered as `warnings`: text, or, with a check
  /// of its own, `{"check", "message"}`.
  private var warnings: [JSONValue] = []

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

  func warn(_ message: String) {
    lock.withLock { warnings.append(.string(message)) }
  }

  func warn(_ message: String, check: String) {
    lock.withLock {
      warnings.append(["check": .string(check), "message": .string(message)])
    }
  }

  /// What the body set and warned of, as an answer gives them: `sets` and `warnings`,
  /// each only when there's some.
  var setsAndWarnings: [String: JSONValue] {
    lock.withLock {
      var answer: [String: JSONValue] = [:]
      if !sets.isEmpty { answer["sets"] = .object(sets) }
      if !warnings.isEmpty { answer["warnings"] = .array(warnings) }
      return answer
    }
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
    try await download(path, checksum: checksum, headers: [:])
  }

  /// docs/extensions/protocol/needs.md § "A download's headers" - recorded with the
  /// need, when there are any.
  func download(_ path: String, checksum: String?, headers: [String: String]) async throws
    -> URL
  {
    var need: [String: JSONValue] = ["path": .string(path)]
    if !headers.isEmpty { need["headers"] = .object(headers.mapValues(JSONValue.string)) }
    try record("downloads", Self.object(need, checksum: checksum))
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
    var answer: [String: JSONValue] = ["statements": .array(steps(input: input))]
    lock.withLock {
      if !signals.isEmpty { answer["signals"] = .object(signals) }
      if !sets.isEmpty { answer["sets"] = .object(sets) }
      if !warnings.isEmpty { answer["warnings"] = .array(warnings) }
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
  /// steps of its own (docs/extensions/protocol/actions.md § "Resolving").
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
