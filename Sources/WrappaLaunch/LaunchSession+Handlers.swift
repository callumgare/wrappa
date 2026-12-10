import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime
import WrappaValues

// A code instruction's use in a launch: its steps as planned when the app was built, an
// instruction step run as the launch runs that instruction, an execute step's work done
// by the app's copy of its handler, unsandboxed, its calls, downloads and triggers
// answered only as declared (docs/extensions/executable-handlers.md § "In a launch";
// docs/extensions/extension-protocol.md § "At launch").
extension LaunchSession {
  /// Whether a node is a code instruction's use, or one of its execute steps.
  static func isCode(_ node: LaunchNode) -> Bool {
    node.json["handler"] != nil || node.json["execute"] != nil
  }

  /// A use: its steps in order, under its handler.
  func runCodeUse(_ node: LaunchNode, handler: JSONValue? = nil) async throws(LaunchFailure)
    -> Flow
  {
    if node.json["execute"] != nil {
      guard let handler else { throw failure(node, "its execute step names no handler") }
      try await runExecute(node, handler: handler)
      return quitSignal != nil ? .quit : .next
    }
    guard let handler = node.json["handler"] else { return .next }
    for json in node.json["steps"]?.arrayValue ?? [] {
      if quitSignal != nil { return .quit }
      if let sideFailure { throw sideFailure }
      let step = LaunchNode(json)
      let flow =
        json["execute"] != nil
        ? try await runCodeUse(step.named(as: node.keyword), handler: handler)
        : try await run(step)
      if flow != .next { return flow }
    }
    return quitSignal != nil ? .quit : .next
  }

  /// An execute step: its input with each value only the launch knows filled in as it's
  /// reached, sent to a fresh process of the app's copy of its handler, with the app's
  /// `Contents/` as its tree and a temporary folder of its own; a failure, or a request
  /// it wasn't planned to make, fails the launch as any step's does.
  private func runExecute(_ node: LaunchNode, handler: JSONValue) async throws(LaunchFailure) {
    guard let program = handler["program"]?.stringValue else {
      throw failure(node, "its handler isn't in the app")
    }
    let input = try filledIn(node)
    let executable = settings.app.contents.appending(path: program)
    stepsStarted += 1
    let number = stepsStarted
    let root = sessionFolder?.folder ?? settings.roots.temporary
    let temp = root.appending(path: "handlers/\(number)", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    } catch {
      throw failure(node, "its temporary folder can't be made: \(error)")
    }
    defer { try? FileManager.default.removeItem(at: temp) }
    let json = node.json
    let needs = json["needs"] ?? [:]
    let names = (json["signals"]?.objectValue ?? [:]).compactMapValues { $0["name"]?.stringValue }
    let declared = json["declared"]?.arrayValue ?? []
    let calls = json["calls"]?.arrayValue ?? []
    let offsets = declared.reduce(into: [0]) {
      $0.append($0.last! + Int($1["nodes"]?.numberValue ?? 1))
    }
    let rules = ExecuteRules(
      calls: declared.map { call in
        .object((call.objectValue ?? [:]).filter { $0.key != "nodes" })
      },
      downloads: needs["downloads"]?.arrayValue ?? [], unlistedDownloads: false,
      signals: (json["signals"]?.objectValue ?? [:]).mapValues { $0["schema"] ?? [:] },
      process: json["process"]?.boolValue ?? false, ready: json["ready"]?.boolValue ?? false)
    let named = node.named
    let downloader = Downloader(
      cache: .standard(
        shared: settings.roots.sharedDownloads, accountCaches: settings.roots.accountCaches),
      access: Access(paths: [], requests: ["*"]), userAgent: "wrappa-launcher")
    let responder = ExecuteResponder(
      rules: rules, named: named,
      runCall: { index in
        let nodes =
          offsets.count > index + 1 ? Array(calls[offsets[index]..<offsets[index + 1]]) : []
        return await self.runCall(nodes)
      },
      fetch: { path, checksum, _ in
        try await Self.fetch(path, checksum: checksum, into: temp, downloader: downloader)
      },
      trigger: { signal, data in
        await self.codeTriggered(names[signal] ?? signal, data)
      })
    let log = self.log
    log?.line("\(named) started its handler, \(program)")
    let work = Task {
      try await ExecuteWork.run(
        .executable(executable),
        request: ExecuteRequest(
          name: json["name"]?.stringValue ?? node.keyword, phase: .launch, input: input,
          tree: settings.app.contents, temp: temp, granted: needs), sandbox: nil,
        environment: environment(step: number),
        responder: responder, output: { _, line in log?.line("\(named): \(line)") })
    }
    handlerWork[number] = work
    defer { handlerWork[number] = nil }
    do {
      try await withTaskCancellationHandler {
        try await work.value
      } onCancel: {
        work.cancel()
      }
    } catch {
      if quitSignal != nil { return }
      throw failure(node, "\(error)")
    }
    log?.line("\(named) ended: its handler's work is done")
  }

  /// Its input, every `{"unknown": <text>}` in it, at any depth, replaced by the value of
  /// the expression the plan recorded for that text, worked out now
  /// (docs/extensions/extension-protocol.md § "At launch").
  private func filledIn(_ node: LaunchNode) throws(LaunchFailure) -> JSONValue {
    var values: [String: JSONValue] = [:]
    for unknown in node.json["unknowns"]?.arrayValue ?? [] {
      guard let text = unknown["unknown"]?.stringValue, let expression = unknown["expression"]
      else { continue }
      values[text] = try value(expression, at: node)
    }
    func fill(_ value: JSONValue) -> JSONValue {
      switch value {
      case .object(let fields):
        if fields.count == 1, case .string(let text)? = fields["unknown"],
          let known = values[text]
        {
          return known
        }
        return .object(fields.mapValues(fill))
      case .array(let items): return .array(items.map(fill))
      default: return value
      }
    }
    return fill(node.json["execute"] ?? .null)
  }

  /// A declared call, run as the launch runs its instruction: answered `ok`, or `ok:
  /// false` with its failure.
  /// docs/extensions/extension-protocol.md § "`call`: running an instruction"
  private func runCall(_ nodes: [JSONValue]) async -> [String: JSONValue] {
    do throws(LaunchFailure) {
      for json in nodes {
        _ = try await run(LaunchNode(json))
      }
      return ["ok": true]
    } catch {
      return ["ok": false, "error": .string(error.message), "log": []]
    }
  }

  /// A trigger of its use's signal, data checked already: heard as any trigger is.
  private func codeTriggered(_ name: String, _ data: JSONValue) {
    deliver(LaunchSignalDecl.key(name), data)
  }

  /// A declared download, fetched as the build allowed it: a pinned one checked and kept
  /// in the Mac's download cache, one that isn't fetched each time
  /// (docs/extensions/executable-handlers.md § "In a launch").
  static func fetch(_ path: String, checksum: String?, into temp: URL, downloader: Downloader)
    async throws -> URL
  {
    let lower = path.lowercased()
    guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else {
      throw ExecuteFailed(
        "\(path) can't be downloaded: only http and https paths can be, until registered "
          + "path schemes are")
    }
    var pinned: Checksum?
    if let checksum {
      guard let parsed = Checksum(checksum) else {
        throw ExecuteFailed("\(checksum) isn't a checksum: it's written sha256:<hex>")
      }
      pinned = parsed
    }
    let name = URL(string: path)?.lastPathComponent ?? ""
    let folder = temp.appending(path: "downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
    let target = folder.appending(path: name.isEmpty || name == "/" ? "download" : name)
    try await downloader.download(
      path, checksum: pinned, mirrors: [], to: target,
      scratch: temp.appending(path: "cache-clones", directoryHint: .isDirectory))
    return target
  }
}

extension LaunchNode {
  /// An execute step, which records no keyword of its own, named by its use's.
  func named(as keyword: String) -> LaunchNode {
    var fields = json.objectValue ?? [:]
    fields["keyword"] = .string(keyword)
    return LaunchNode(.object(fields))
  }
}
