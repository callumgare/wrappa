import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// A code instruction's execute step, built: its handler asked to do its work in the
// stage's tree, sandboxed to what it said it needs, its calls, downloads and triggers
// answered as it goes (docs/extensions/executable-handlers.md § "When it's built").
extension Builder {
  func runExecute(
    _ planned: PlannedStatement, _ execute: PlannedExecute, context: BuildStepContext,
    at place: ExecutePlace, lines: LastLines, runner: RunnerWork? = nil,
    typeMount: TypeMountWork? = nil
  ) async throws {
    let (step, contents, bus) = (place.step, place.contents, place.bus)
    guard let implementation = planned.handler?.implementation else {
      throw WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: its handler wasn't read", step: step)
    }
    try Task.checkCancellation()
    try Self.checkUnchanged(implementation.program, sha256: planned.handler?.sha256)
    let temporary = try runner?.temporary ?? context.temporaryFolder()
    let (granted, needs) = try await grant(execute.needs, context: context, contents: contents)
    var placed: [PlacedMount] = []
    // A mount type's mounts need is in place already, from before its first place step.
    if !needs.mounts.isEmpty && typeMount == nil {
      placed = try await context.placeMounts(needs.mounts)
    }
    let (sandbox, environment) = try await workSandbox(
      implementation, needs: needs, context: context, runner: runner)
    runner?.made?(sandbox, environment)
    let access = await context.access
    var rules = ExecuteRules(
      calls: execute.declared.map(\.call),
      downloads: execute.needs["downloads"]?.arrayValue ?? [],
      unlistedDownloads: execute.needs["unlisted-downloads"]?.boolValue ?? false,
      signals: execute.signals.mapValues(\.schema), process: execute.process,
      ready: execute.ready)
    rules.folder = planned.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
    let keys = execute.signals.mapValues(\.key)
    let offsets = execute.declared.reduce(into: [0]) { $0.append($0.last! + $1.nodes) }
    let responder = ExecuteResponder(
      rules: rules, named: step.label,
      runCall: { index in
        await self.runCall(
          Array(execute.calls[offsets[index]..<offsets[index + 1]]), index: index, at: place)
      },
      fetch: Self.fetcher(access: access, context: context),
      trigger: { [useRun = step.run.flatMap { plan.run($0)?.parent } ?? step.run] signal, data in
        guard let key = keys[signal] else { return }
        await bus?.codeTriggered(key, data, use: useRun, run: step.run)
      })
    if let hooks = runner?.hooks { await responder.hook(hooks) }
    if let setAside = typeMount?.setAside { await responder.allowSetAside(setAside) }
    let events = self.events
    // docs/extensions/executable-handlers.md § "As a process" - its standard output and
    // standard error are the process's stdout and stderr, and so its output.
    let outputFiles = runner?.outputFiles
    let process = runner?.process
    var sparing: (@Sendable () -> Set<pid_t>)?
    if let container = runner?.container {
      sparing = { Set(container.handedMembers()) }
    }
    do {
      try await ExecuteWork.run(
        implementation,
        request: {
          var request = ExecuteRequest(
            name: execute.name, phase: .build, input: execute.input, tree: contents,
            temp: temporary, granted: granted)
          request.provider = execute.provider
          if runner != nil, execute.provider == .commandRunner, let deadline = Self.deadline {
            request.timeLeft = max(0, deadline.timeIntervalSinceNow)
          }
          return request
        }(), sandbox: sandbox, environment: environment,
        responder: responder,
        output: { stream, line in
          lines.append(line)
          outputFiles?.write(stream, line)
          events.send(
            .output,
            BuildEvent.outputFields(
              run: step.run, process: process, stream: stream.rawValue, line: line))
        }, helloTimeLimit: wrappa.handlers.limits.hello,
        sparing: sparing)
    } catch {
      await context.removeMounts(placed)
      throw error
    }
    await context.removeMounts(placed)
  }

  /// An execute step's sandbox and environment: its handler's own, with what its needs
  /// grant, and for a runner's work its containment and temporary folder.
  private func workSandbox(
    _ implementation: HandlerImplementation, needs: GrantedNeeds, context: BuildStepContext,
    runner: RunnerWork?
  ) async throws -> (SandboxProfile, [String: String]) {
    var sandbox = await context.handlerSandbox(
      own: implementation.own, exact: implementation.exact, network: needs.network)
    // docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes" - a runner's work for
    // a RUN or START is contained, as the RUN's command would be.
    if let runner {
      if let own = runner.temporary { sandbox.readWrite.append(own) }
      if let container = runner.container { sandbox.containerRules = container.profileRules }
    }
    let searchPath = try await context.usePrograms([])
    var environment = [
      "PATH": (implementation.pathFolders + needs.searchPath + searchPath)
        .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        .joined(separator: ":"),
      "LANG": "en_US.UTF-8",
    ]
    #if DEBUG
      if implementation.core != nil {
        environment.merge(wrappa.configuration.coreModuleEnvironment) { $1 }
      }
    #endif
    return (sandbox, environment)
  }

  /// The file a handler runs as, hashed as it's run or copied: it must be the file the
  /// build was planned with, its SHA-256 the plan's. A pinned one runs from its checked
  /// copy, which can't change; an unpinned one is read where it's registered, which can
  /// (docs/extensions/executable-handlers.md § "Registering one").
  static func checkUnchanged(_ program: URL, sha256 expected: String?) throws {
    // A core module's handlers are compiled into wrappa: no file to check.
    guard let expected, !expected.isEmpty else { return }
    let found: Checksum
    do {
      found = try Checksum.ofSynchronously(program)
    } catch {
      throw ExecuteFailed(
        "the handler \(program.path(percentEncoded: false)) can't be read: \(error)")
    }
    guard found.description == "sha256:\(expected)" else {
      let changed =
        "the handler \(program.path(percentEncoded: false)) changed since the build was "
        + "planned: it was sha256:\(expected)"
      throw ExecuteFailed(changed + ", and is \(found)", forHandler: changed)
    }
  }

  /// What an execute step's needs grant, as its `execute` is told (its needs as checked: a
  /// program's path as found, a mount's target, a store's folder), and what they make of
  /// its sandbox: each path read checked again, and its checksum before the step starts
  /// (docs/extensions/extension-protocol.md § "What it needs").
  func grant(_ needs: JSONValue, context: BuildStepContext, contents: URL)
    async throws -> (
      JSONValue, GrantedNeeds
    )
  {
    var granted = needs.objectValue ?? [:]
    var made = GrantedNeeds()
    var fsAccess: [JSONValue] = []
    for item in needs["fs-access"]?.arrayValue ?? [] {
      var item = item
      if let program = item["program"]?.stringValue {
        let (path, searchPath) = try await context.neededProgram(program)
        made.searchPath += searchPath
        item = item.setting("found", .string(path))
      }
      if let path = item["path"]?.stringValue {
        let url = try await context.fsAccess(path, checksum: item["checksum"]?.stringValue)
        if let checksum = item["checksum"]?.stringValue {
          do {
            try FileChecksum.verify(url, matches: checksum)
          } catch {
            throw ExecuteFailed("its needed \(path): ", error)
          }
        }
      }
      fsAccess.append(item)
    }
    if needs["fs-access"] != nil { granted["fs-access"] = .array(fsAccess) }
    // docs/isolation.md § "When it's checked" - each URL checked again as it's granted,
    // allowed as planning checked it, whoever's needs they are: the sandbox can only give
    // it the whole network, so nothing unchecked turns that on. A checksum allows nothing
    // (docs/extensions/extension-protocol.md § "What it needs").
    let access = await context.access
    let network = needs["network-access"]?.arrayValue ?? []
    for item in network {
      guard let url = item["url"]?.stringValue, access.allowsRequest(url) else {
        throw ExecuteFailed(
          "its work needs network access to \(item["url"]?.stringValue ?? item.jsonText), "
            + "which nothing allows (--allow-net-req)")
      }
    }
    made.network = !network.isEmpty
    var mounts: [JSONValue] = []
    for item in needs["mounts"]?.arrayValue ?? [] {
      let spec: MountSpec
      do {
        spec = try MountSpec.parse(item)
      } catch {
        throw ExecuteFailed("its mounts need: \(error.message)")
      }
      made.mounts.append(spec)
      let target = contents.appending(path: try AppPath.normalize(spec.target))
      mounts.append(item.setting("folder", .string(target.path(percentEncoded: false))))
    }
    if needs["mounts"] != nil { granted["mounts"] = .array(mounts) }
    var stores: [JSONValue] = []
    for item in needs["stores"]?.arrayValue ?? [] {
      guard let path = item["path"]?.stringValue, let (name, inside) = StorePath.split(path),
        let normalized = StorePath.normalize(inside)
      else { throw ExecuteFailed("its stores need \(item.jsonText) isn't a store's path") }
      let folder = try await context.storeFolder(
        name, path: normalized, write: item["write"]?.boolValue ?? false)
      stores.append(item.setting("folder", .string(folder.path(percentEncoded: false))))
    }
    if needs["stores"] != nil { granted["stores"] = .array(stores) }
    return (.object(granted), made)
  }

  /// How the work's downloads are fetched: as `fetch` does, with what the build allows.
  static func fetcher(access: Access, context: BuildStepContext) -> ExecuteResponder.Fetcher {
    { path, checksum, headers, declared in
      try await fetch(
        path, checksum: checksum, headers: headers, declared: declared, access: access,
        context: context)
    }
  }

  /// A download the work asks for, as an `ADD` of its path: one it didn't list checked
  /// against the build's rules now (allowed, or pinned by the checksum it gives), then
  /// downloaded into its temporary folder, a pinned one through the download cache
  /// (docs/extensions/extension-protocol.md § "`download`: getting a file").
  static func fetch(
    _ path: String, checksum: String?, headers: [String: String] = [:], declared: Bool,
    access: Access, context: BuildStepContext
  ) async throws -> URL {
    let lower = path.lowercased()
    // docs/extensions/extension-protocol.md § "What it needs" - a downloads need is
    // allowed as an `ADD` of its path: another stage's file, built before the step, is
    // cloned into the work's temporary folder, so what the work does to it stays there.
    if let (stage, inside) = StagePath.split(path) {
      guard declared else {
        throw ExecuteFailed("\(path) is another stage's, which only a declared download reaches")
      }
      let tree = try context.stageContents(stage)
      let file = try AppPath.resolve(inside, in: tree)
      guard Access.realPath(file).pathComponents.starts(with: Access.realPath(tree).pathComponents),
        FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
      else { throw ExecuteFailed("\(path) isn't in the stage \(stage)'s tree") }
      let folder = try context.temporaryFolder().appending(
        path: "downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let copy = folder.appending(
        path: file.lastPathComponent.isEmpty ? "download" : file.lastPathComponent)
      try FileManager.default.copyItem(at: Access.realPath(file), to: copy)
      return copy
    }
    // docs/extensions/extension-points.md § "Downloading" - one a registered scheme's
    // program downloads, as planned.
    if await context.downloadedByHandler(path) {
      guard declared else {
        throw ExecuteFailed(
          "\(path) is a registered scheme's, which only a declared download reaches")
      }
      return try await context.download(
        path, checksum: checksum, mirrors: [], name: RequestURL.name(of: path) ?? "download")
    }
    if !path.contains("://") {
      // Only as declared: a handler's own checksum never pins a file of the Mac's.
      guard declared else {
        throw ExecuteFailed(
          "\(path) is a file of the Mac's, which only a declared download reaches")
      }
      return try await copy(path, checksum: checksum, context: context)
    }
    guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else {
      throw ExecuteFailed(
        "\(path) can't be downloaded: only http and https paths can be, and a registered "
          + "scheme's that its program downloads")
    }
    if !declared && checksum == nil && !access.allowsRequest(path) {
      throw ExecuteFailed(
        "\(path) isn't allowed: nothing allows the request (--allow-net-req), and no "
          + "checksum pins it")
    }
    // docs/extensions/extension-protocol.md § "A download's headers" - only an http or
    // https URL wrappa downloads itself has them, as planned.
    return try await context.download(
      path, checksum: checksum, mirrors: [], name: Downloader.name(of: path), headers: headers)
  }

  /// A download of a file or folder of the Mac's, by its path written in full, as an `ADD`
  /// of it reads it: checked again as it's read (allowed, or pinned by its checksum, which
  /// is checked), then copied into the work's temporary folder, so the work reads the copy
  /// and what it does to it stays there; the source itself stays out of its sandbox
  /// (docs/extensions/extension-protocol.md § "`download`: getting a file").
  static func copy(_ path: String, checksum: String?, context: BuildStepContext) async throws
    -> URL
  {
    let source = try await context.allowedRead(path, checksum: checksum)
    let real = Access.realPath(source)
    guard FileManager.default.fileExists(atPath: real.path(percentEncoded: false)) else {
      throw ExecuteFailed("\(path) isn't there to download")
    }
    if let checksum {
      do {
        try FileChecksum.verify(real, matches: checksum)
      } catch {
        // The hash found is wrappa's own to show, never the handler's to learn.
        throw ExecuteFailed("\(path): ", error)
      }
    }
    let folder = try context.temporaryFolder().appending(
      path: "downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let name = source.lastPathComponent
    let copy = try Downloader.target(
      named: name.isEmpty || name == "/" ? "download" : name, in: folder)
    try FileManager.default.copyItem(at: real, to: copy)
    return copy
  }

  /// A declared call, run as wrappa planned it, part of its step: answered `ok`, or
  /// `ok: false` with its error and its last lines
  /// (docs/extensions/extension-protocol.md § "`call`: running an instruction").
  func runCall(_ nodes: [PlannedStatement], index: Int, at place: ExecutePlace) async -> [String:
    JSONValue]
  {
    let lines = LastLines()
    do {
      // A call to another code instruction runs its execute steps, each with its own
      // handler and calls, part of this step.
      for node in nodes.flatMap(\.executed) {
        try await run(
          node, step: place.step, contents: place.contents, work: place.work,
          stages: place.stages, session: place.session, mounts: place.mounts,
          stage: place.stage, prefetched: place.prefetched, bus: place.bus, lines: lines,
          call: place.call.map { "\($0)-\(index)" } ?? "\(index)")
      }
      return ["ok": true]
    } catch {
      // docs/extensions/extension-protocol.md § "`download`: getting a file" - never what
      // the handler may not learn (a file's hash).
      let summary = (error as? WrappaError)?.toldToHandler ?? toldToHandler(error)
      let log = (error as? WrappaError)?.lastLines ?? lines.lines
      return [
        "ok": false, "error": .string(summary), "log": .array(log.map(JSONValue.string)),
      ]
    }
  }
}

/// Where an execute step runs in its build: what `Builder.run` was given for it, which its
/// calls are run with.
/// A mount type's place or remove step's work: its mounts need placed already, and for a
/// place step of a type that replaces its target, how it has a path set aside.
struct TypeMountWork {
  var setAside: ExecuteResponder.SetAside?
}

struct ExecutePlace {
  var step: BuildStep
  var contents: URL
  var work: URL
  var stages: [String: URL]
  var session: BuildSession
  var mounts: BuildMounts
  var stage: Int
  var bus: SignalBus?
  /// Its calls' downloads no checksum pins, fetched while looking for its layer, which
  /// each call adds (docs/building/layers.md § "What a source adds to a key").
  var prefetched: [String: Result<Prefetched, any Error>] = [:]
  /// The call it's part of, when it's a call's own execute step: its indexes' path.
  var call: String?
}

/// A command runner's work for a `RUN` or `START`, beside an execute step's own: what
/// finds the processes it starts, what it says of its process, a temporary folder that
/// outlives its step (a `START`'s), and its sandbox and environment as made, which its
/// `stop` is run with.
struct RunnerWork: Sendable {
  var container: Container?
  var hooks: ProcessHooks
  var temporary: URL?
  var made: (@Sendable (SandboxProfile, [String: String]) -> Void)?
  /// For work run as a process, the process's `stdout`, `stderr` and `output`, which its
  /// work's lines are written to.
  var outputFiles: ProcessOutputFiles?
  /// For a `START`'s process, its name as its events give it: its work's lines are the
  /// process's (docs/swift-api.md § "Every run is in the plan").
  var process: String?
}

/// What an execute step's needs make of its work: its mounts, its network, the search path
/// its programs add.
struct GrantedNeeds {
  var mounts: [MountSpec] = []
  var network = false
  var searchPath: [String] = []
}
