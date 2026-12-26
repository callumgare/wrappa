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
// docs/extensions/protocol/messages.md § "At launch").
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
      // docs/wrapp/states-and-signals.md § "Arming a signal" - a code instruction run as
      // a process arms what its --monitor-process names with the process, while it runs.
      if node.json["process"]?.boolValue == true,
        node.allOptions.contains(where: { $0.name == "monitor-process" })
      {
        try await runRunnerProcess(node, node, handler: handler, by: nil)
      } else {
        try await runExecute(node, handler: handler)
      }
      return quitSignal != nil ? .quit : .next
    }
    guard let handler = node.json["handler"] else { return .next }
    for json in node.json["statements"]?.arrayValue ?? [] {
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
    stepsStarted += 1
    let number = stepsStarted
    let temp = try handlerTemp(number, at: node)
    defer { try? FileManager.default.removeItem(at: temp) }
    let work = try executeWork(node, handler: handler, number: number, temp: temp)
    try await awaitWork(work, number: number, at: node)
  }

  /// A temporary folder of its own for a handler's work, in the session folder.
  func handlerTemp(_ number: Int, at node: LaunchNode) throws(LaunchFailure) -> URL {
    let root = sessionFolder?.folder ?? settings.roots.temporary
    let temp = root.appending(path: "handlers/\(number)", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    } catch {
      throw failure(node, "its temporary folder can't be made: \(error)")
    }
    return temp
  }

  /// Waits for an execute step's work, which a quit cancels, as the step's: its failure
  /// the step's.
  func awaitWork(_ work: Task<Void, any Error>, number: Int, at node: LaunchNode)
    async throws(LaunchFailure)
  {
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
      var failed = failure(node, "\(error)")
      // docs/extensions/protocol/needs.md § "`download`: getting a file" - what a
      // handler may not learn (a file's hash) kept apart, for a call's answer.
      if error is any AnsweredToHandler {
        failed.forHandler = failure(node, toldToHandler(error)).message
      }
      throw failed
    }
    log?.line("\(node.named) ended: its handler's work is done")
  }

  /// An execute step's work, started: a command runner's (`hooks` given) sent with no
  /// name, as the command runner's, its process steps telling the launch of the process.
  /// `context`, a runner's, is sent with it; `handlerPid` is given its handler's process
  /// once it has started, and `programs` a core module's programs as they start. `runner` says whether it's a command runner's, which by default
  /// work given `hooks` is. Work run as a process writes its lines to `outputFiles`, its
  /// process's `stdout`, `stderr` and `output`
  /// (docs/extensions/executable-handlers.md § "As a process").
  func executeWork(
    _ node: LaunchNode, handler: JSONValue, number: Int, temp: URL, hooks: ProcessHooks? = nil,
    context: JSONValue? = nil, handlerPid: Locked<pid_t?>? = nil,
    programs: CoreProgramRoots? = nil, handed: LaunchHanded? = nil,
    provider: Provider? = nil, providerName: String = "", asides: SetAsides? = nil,
    runner: Bool? = nil, outputFiles: ProcessOutputFiles? = nil
  ) throws(LaunchFailure) -> Task<Void, any Error> {
    let isRunner = runner ?? (hooks != nil)
    guard let implementation = try launchHandler(handler, at: node) else {
      throw failure(node, "its handler isn't in the app")
    }
    let input = try filledIn(node)
    let json = node.json
    let needs = json["needs"] ?? [:]
    let granted = try granted(needs, at: node)
    let names = (json["signals"]?.objectValue ?? [:]).compactMapValues { $0["name"]?.stringValue }
    let declared = json["declared"]?.arrayValue ?? []
    let calls = json["calls"]?.arrayValue ?? []
    let offsets = declared.reduce(into: [0]) {
      $0.append($0.last! + Int($1["nodes"]?.numberValue ?? 1))
    }
    let named = node.named
    let downloader = schemeDownloader(json, temp: temp, environment: environment(step: number))
    let responder = ExecuteResponder(
      rules: Self.executeRules(json), named: named,
      runCall: { index in
        let nodes =
          offsets.count > index + 1 ? Array(calls[offsets[index]..<offsets[index + 1]]) : []
        return await self.runCall(nodes)
      },
      fetch: { [downloader] path, checksum, headers, _ in
        try await Self.fetch(
          path, checksum: checksum, headers: headers, into: temp, downloader: downloader)
      },
      trigger: { signal, data in
        await self.codeTriggered(names[signal] ?? signal, data)
      })
    var request = ExecuteRequest(
      name: isRunner ? "" : json["name"]?.stringValue ?? node.keyword, phase: .launch,
      input: input, tree: settings.app.contents, temp: temp, granted: granted)
    // docs/extensions/protocol/actions.md § "Running a command" - a command runner's
    // execute step is sent as the runner's.
    if isRunner { request.provider = .commandRunner }
    // docs/extensions/protocol/actions.md § "The actions" - an editor's is sent as the
    // editor's, with no name; a mount type's as the type's, by its name.
    if let provider {
      request.provider = provider
      request.name = providerName
    }
    var setAside: ExecuteResponder.SetAside?
    if let asides {
      let writable = Self.writableFolders(granted)
      let app = settings.app.contents.deletingLastPathComponent()
      let journals = setAsideJournals()
      setAside = { path in
        try await Self.setAside(
          path, writable: writable, app: app, asides, journals: journals)
      }
    }
    request.context = context
    let log = self.log
    log?.line("\(named) started its handler, \(implementation.shown)")
    let environment = environment(step: number)
    var sparing: (@Sendable () -> Set<pid_t>)?
    if let handed { sparing = { Set(handed.handedMembers()) } }
    // docs/modules/wine/prefix.md § "At launch" - what a core module closes at the launch's end.
    // Made outside the task, which holds the session only while it runs.
    let launchEnd: CoreLaunchEnd = { [weak self] key, body in await self?.atLaunchEnd(key, body) }
    let windowHost = ui.windowHost
    return Task { [request, sparing, setAside] in
      if let hooks { await responder.hook(hooks) }
      if let setAside { await responder.allowSetAside(setAside) }
      _ = try await ExecuteWork.run(
        implementation, request: request, sandbox: nil, environment: environment,
        responder: responder,
        output: { stream, line in
          log?.line("\(named): \(line)")
          outputFiles?.write(stream, line)
        },
        helloTimeLimit: settings.helloLimit,
        onStarted: { pid in handlerPid?.set(pid) },
        sparing: sparing,
        launch: CoreLaunchHooks(
          // docs/app-runtime.md § "The error window" - what a core module's work says the
          // launch waits for is written to the log.
          waitingFor: { text in log?.line(LaunchLog.waitingLine(text)) },
          launchEnd: launchEnd,
          programs: programs, windowHost: windowHost))
    }
  }

  /// What an execute step's work may ask for: only what its node, as planned, declares.
  private static func executeRules(_ json: JSONValue) -> ExecuteRules {
    ExecuteRules(
      calls: (json["declared"]?.arrayValue ?? []).map { call in
        .object((call.objectValue ?? [:]).filter { $0.key != "nodes" })
      },
      downloads: json["needs"]?["downloads"]?.arrayValue ?? [], unlistedDownloads: false,
      signals: (json["signals"]?.objectValue ?? [:]).mapValues { $0["schema"] ?? [:] },
      process: json["process"]?.boolValue ?? false, ready: json["ready"]?.boolValue ?? false)
  }

  /// The downloader a launch's work's declared downloads are fetched with: into the Mac's
  /// download cache, a registered scheme's sent to the app's copy of its program, in the
  /// `launch` phase, then checked and kept as any download is
  /// (docs/extensions/protocol/messages.md § "At launch").
  private func schemeDownloader(_ json: JSONValue, temp: URL, environment: [String: String])
    -> Downloader
  {
    var downloader = Downloader(
      cache: .standard(
        shared: settings.roots.sharedDownloads, accountCaches: settings.roots.accountCaches),
      access: Access(paths: [], requests: ["*"]), userAgent: "wrappa-launcher")
    for handling in json["handled-by"]?.arrayValue ?? [] {
      guard handling["point"] == "path-scheme", let url = handling["url"]?.stringValue
      else { continue }
      let found = launchHandler(handling["handler"])
      guard case .success(let named) = found, let program = named else {
        if case .failure(let unusable) = found {
          downloader.handlers[url] = { _ in throw unusable }
        }
        continue
      }
      downloader.handlers[url] = { file in
        try await self.schemeDownload(
          url, program: program, handling: handling, into: file, temp: temp,
          environment: environment,
          fetch: { path, checksum, headers in
            // Its own declared downloads, fetched as the step's are, through the same
            // schemes.
            let downloader = await self.schemeDownloader(
              json, temp: temp, environment: environment)
            return try await Self.fetch(
              path, checksum: checksum, headers: headers, into: temp, downloader: downloader)
          })
      }
    }
    return downloader
  }

  /// What its needs grant, as its `execute` is told: its needs as the plan recorded them,
  /// each `stores` need with its `folder`, in the store as the launch opened it (made, for
  /// one it writes), as a build grants one
  /// (docs/extensions/protocol/messages.md § "At launch").
  private func granted(_ needs: JSONValue, at node: LaunchNode) throws(LaunchFailure)
    -> JSONValue
  {
    guard var granted = needs.objectValue, let items = needs["stores"]?.arrayValue else {
      return needs
    }
    var stores: [JSONValue] = []
    for item in items {
      guard let path = item["path"]?.stringValue, let (name, rest) = StorePath.split(path),
        let inside = StorePath.normalize(rest)
      else { throw failure(node, "its stores need \(item.jsonText) isn't a store's path") }
      let contents = try storeFolder(name, path: path, at: node)
      let folder = inside.isEmpty ? contents : contents.appending(path: inside)
      if item["write"]?.boolValue == true {
        do {
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
          throw failure(node, "its store's folder \(path) can't be made: \(error)")
        }
      }
      var fields = item.objectValue ?? [:]
      fields["folder"] = .string(ExecuteWork.plain(folder))
      stores.append(.object(fields))
    }
    granted["stores"] = .array(stores)
    return .object(granted)
  }

  /// A declared call, run as the launch runs its instruction: answered `ok`, or `ok:
  /// false` with its failure.
  /// docs/extensions/protocol/needs.md § "`call`: running an instruction"
  func runCall(_ nodes: [JSONValue]) async -> [String: JSONValue] {
    let lines = CallLines()
    let failed: LaunchFailure? = await Self.$callLines.withValue(lines) {
      do throws(LaunchFailure) {
        for json in nodes {
          _ = try await run(LaunchNode(json))
        }
        return nil
      } catch {
        return error
      }
    }
    guard let failed else { return ["ok": true] }
    return [
      "ok": false, "error": .string(failed.forHandler ?? failed.message),
      "log": .array(lines.lines.map(JSONValue.string)),
    ]
  }

  /// A trigger of its use's signal, data checked already: heard as any trigger is.
  func codeTriggered(_ name: String, _ data: JSONValue) {
    deliver(LaunchSignalDecl.key(name), data)
  }

  /// A declared download, fetched as the build allowed it: a pinned one checked and kept
  /// in the Mac's download cache, one that isn't fetched each time,
  /// with its headers (docs/extensions/protocol/messages.md § "At launch").
  static func fetch(
    _ path: String, checksum: String?, headers: [String: String] = [:], into temp: URL,
    downloader: Downloader
  ) async throws -> URL {
    let lower = path.lowercased()
    guard
      lower.hasPrefix("https://") || lower.hasPrefix("http://") || downloader.handlers[path] != nil
    else {
      throw ExecuteFailed(
        "\(path) can't be downloaded: only http and https paths can be, and a registered "
          + "scheme's that its program downloads")
    }
    var pinned: Checksum?
    if let checksum {
      guard let parsed = Checksum(checksum) else {
        throw ExecuteFailed("\(checksum) isn't a checksum: it's written sha256:<hex>")
      }
      pinned = parsed
    }
    let folder = temp.appending(path: "downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
    let target = try Downloader.target(named: Downloader.name(of: path), in: folder)
    try await downloader.download(
      path, checksum: pinned, mirrors: [], to: target,
      scratch: temp.appending(path: "cache-clones", directoryHint: .isDirectory),
      headers: headers)
    return target
  }
}

extension LaunchSession {
  /// A registered scheme's download at launch: the app's copy of its program sent
  /// `download` in the launch phase, with a temporary folder of its own, its needs granted
  /// as planned, its declared calls run and its declared downloads fetched as a launch's
  /// are; the file or folder it
  /// answers, which must be its own in that folder, moved to where wrappa takes it from.
  /// docs/extensions/protocol/actions.md § "Example: a path scheme that downloads"
  func schemeDownload(
    _ url: String, program: HandlerImplementation, handling: JSONValue, into file: URL,
    temp: URL,
    environment: [String: String],
    fetch: @escaping @Sendable (String, String?, [String: String]) async throws -> URL
  ) async throws {
    let scheme = String(url[..<(url.range(of: "://")?.lowerBound ?? url.endIndex)])
    let folder = temp.appending(
      path: "\(scheme)-download-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let needs = handling["needs"] ?? [:]
    var request = ExecuteRequest(
      name: scheme, phase: .launch, input: .null, tree: temp, temp: folder, granted: needs)
    request.provider = .pathScheme
    request.action = "download"
    request.path = url
    let declared = handling["declared"]?.arrayValue ?? []
    let calls = handling["calls"]?.arrayValue ?? []
    let offsets = declared.reduce(into: [0]) {
      $0.append($0.last! + Int($1["nodes"]?.numberValue ?? 1))
    }
    let answer = try await ExecuteWork.run(
      program, request: request, sandbox: nil, environment: environment,
      responder: ExecuteResponder(
        rules: ExecuteRules(
          calls: declared.map { .object(($0.objectValue ?? [:]).filter { $0.key != "nodes" }) },
          downloads: needs["downloads"]?.arrayValue ?? [], unlistedDownloads: false,
          signals: [:], process: false, ready: false),
        named: "the path scheme \(scheme)",
        runCall: { index in
          let nodes =
            offsets.count > index + 1 ? Array(calls[offsets[index]..<offsets[index + 1]]) : []
          return await self.runCall(nodes)
        },
        // docs/extensions/protocol/messages.md § "At launch" - its declared downloads
        // fetched as a launch's own, as the build fetches them.
        fetch: { path, checksum, headers, _ in try await fetch(path, checksum, headers) },
        trigger: { _, _ in }),
      output: { _, _ in }, helloTimeLimit: settings.helloLimit)
    guard let path = answer["path"]?.stringValue, path.hasPrefix("/") else {
      throw ExecuteFailed(
        "the path scheme \(scheme) answered download of \(url) with no file or folder")
    }
    // docs/extensions/protocol/actions.md § "Resolving" - taken out of the handler's
    // folder first, then checked as its own, so nothing it left running changes it in
    // between.
    let aside = (sessionFolder?.folder ?? settings.roots.temporary).appending(
      path: "taken", directoryHint: .isDirectory)
    let taken = try HandlerOutput.take(
      URL(fileURLWithPath: path), in: folder, aside: aside, by: scheme, url: url)
    defer { try? FileManager.default.removeItem(at: taken.deletingLastPathComponent()) }
    try FileManager.default.moveItem(at: taken, to: file)
  }
}
