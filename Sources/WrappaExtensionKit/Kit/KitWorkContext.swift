import Foundation

/// What a body is given when its execute step runs, in `build` or `launch`: it's run
/// from the first `step.work`, the work done, its calls, downloads and triggers sent to
/// wrappa as requests (docs/extensions/swift-handlers.md § "When it's planned, built and linted").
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
  /// docs/internals/sandbox-and-processes.md § "Core modules".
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

  /// Its headers were declared when it was planned: the request names the path alone
  /// (docs/extensions/protocol/needs.md § "A download's headers").
  func download(_ path: String, checksum: String?, headers: [String: String]) async throws
    -> URL
  {
    try await download(path, checksum: checksum)
  }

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
