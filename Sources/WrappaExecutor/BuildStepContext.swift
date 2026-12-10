import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaRuntime

/// What an instruction's body is given when its step is built: its needs checked again
/// as they're used, and its work done in the stage's tree, sandboxed to what it needs
/// (docs/extensions/executable-handlers.md § "When it's built").
package actor BuildStepContext: CoreStepContext {
  /// The tree's `Contents/` folder.
  package let contents: URL
  package let access: Access
  /// The step's temporary folder, made for it and removed after it.
  package let temporary: URL
  /// The trees of the stages built before it, their `Contents/` folders, by name.
  package let stages: [String: URL]
  /// What downloads its URLs; nil where nothing may be downloaded.
  package let downloader: Downloader?
  /// What the build's steps share: what's alive, and the search path.
  package let session: BuildSession?
  /// Where the step is: its number in the run order, its stage's place in the plan, and
  /// its line's `AS` name.
  package let place: StepPlace
  /// A folder of the step's that it can't reach, for what finds its processes.
  package let containment: URL
  private let onOutput: @Sendable (OutputStream, String) -> Void
  /// Hands on a warning about the step: what its processes left that couldn't be ended.
  private let onWarning: @Sendable (String) -> Void
  private var network = false
  var reads: [URL] = []
  /// What the programs it uses let it read and run, and the links they were found through.
  var programPaths: [URL] = []
  var programLinks: [URL] = []
  /// The store folders an execute step's `stores` needs reach, to write and to read.
  var grantedWrites: [URL] = []
  var grantedReads: [URL] = []
  /// What the build's steps share of stores and mounts; nil where nothing's mounted.
  package let mounts: BuildMounts?
  /// The stores the step reaches, by the name it writes each under.
  package let stores: [String: BuildStore]
  /// The folder a mount's relative source is in: its line's file's.
  package let folder: URL?
  /// Its mounts' `stage://` sources as written, each as the plan names it.
  package let stageSources: [String: String]
  /// What the step's own mounts link to outside the tree, which it may write.
  var placedOutside: [URL] = []
  /// The locks it holds for reading a store by its path, until it ends.
  var stepLocks: [StoreLockKey] = []
  /// What the step's processes tell the build's signals; nil where nothing listens.
  package let signals: (any StepSignals)?
  /// What each download got, by its URL: the hash a download without a checksum adds to
  /// the step's key (docs/building/layers.md § "What a source adds to a key").
  package private(set) var downloaded: [String: Checksum] = [:]
  /// Downloads no checksum pins, fetched while the build looked for a layer, by URL: the
  /// step adds that file, or fails as the fetch did, never downloading it twice
  /// (docs/wrappfile/instructions.md § "ADD").
  package let prefetched: [String: Result<Prefetched, any Error>]
  /// What registered handlers do of the step: the downloads a path scheme's handler
  /// makes, and the levels an unpacker unpacks (docs/extensions/extension-points.md
  /// § "Which one is used").
  package private(set) var handling: StepHandling?

  /// Gives the step what registered handlers do of it.
  package func handle(_ handling: StepHandling) {
    self.handling = handling
  }

  package func downloadedByHandler(_ url: String) -> Bool {
    handling?.downloads[url] != nil
  }

  package func unpackWithHandler(
    _ archive: URL, level: Int, path: String?, temporary: URL, mount: String?
  ) async throws -> UnpackedByHandler? {
    guard let unpack = handling?.unpack else { return nil }
    return try await unpack(archive, level, path, mount)
  }

  package init(
    contents: URL, access: Access, temporary: URL, stages: [String: URL] = [:],
    downloader: Downloader? = nil, session: BuildSession? = nil, place: StepPlace = StepPlace(),
    containment: URL? = nil, mounts: BuildMounts? = nil, stores: [String: BuildStore] = [:],
    folder: URL? = nil, stageSources: [String: String] = [:],
    signals: (any StepSignals)? = nil, prefetched: [String: Result<Prefetched, any Error>] = [:],
    onWarning: @escaping @Sendable (String) -> Void = { _ in },
    onOutput: @escaping @Sendable (OutputStream, String) -> Void
  ) {
    self.mounts = mounts
    self.signals = signals
    self.prefetched = prefetched
    self.stores = stores
    self.folder = folder
    self.stageSources = stageSources
    self.onWarning = onWarning
    self.session = session
    self.place = place
    self.containment =
      containment
      ?? temporary.deletingLastPathComponent().appending(
        path: "containment-\(UUID().uuidString)", directoryHint: .isDirectory)
    self.contents = contents
    self.access = access
    self.temporary = temporary
    self.stages = stages
    self.downloader = downloader
    self.onOutput = onOutput
  }

  package nonisolated var phase: Phase { .build }
  package nonisolated var usedIn: Use { .build }

  package nonisolated func tree() throws -> URL { contents }

  /// Checked again as it's read, as a link can change between planning and the step
  /// (docs/isolation.md § "When it's checked").
  package func fsAccess(_ path: String, checksum: String?) async throws -> URL {
    let url = try allowedRead(path, checksum: checksum)
    reads.append(url)
    return url
  }

  /// A path of the Mac's, checked again as `fsAccess` checks it, but not given to the
  /// step's sandbox: what wrappa reads for it, such as a bind mount's source, which the
  /// step reads only as the copy in its tree.
  package func allowedRead(_ path: String, checksum: String?) throws -> URL {
    let url = URL(fileURLWithPath: path)
    if checksum == nil && !access.allows(url) {
      throw Refusal("\(path) is outside the app, and nothing allows reading it")
    }
    return url
  }

  /// Checked again when built, as planning did (docs/isolation.md § "When it's checked").
  package func requestAccess(_ url: String, pinned: Bool) async throws {
    // docs/extensions/extension-points.md § "Downloading" - a registered scheme's handler
    // downloads it, with the network access it was allowed.
    if handling?.downloads[url] != nil { return }
    if !pinned && !access.allowsRequest(url) {
      throw Refusal("\(url) isn't allowed, and isn't pinned by a checksum: nothing requests it")
    }
  }

  package func download(_ url: String, checksum: String?, mirrors: [String], name: String)
    async throws -> URL
  {
    guard var downloader else { throw Refusal("nothing may be downloaded here") }
    downloader.handlers = handling?.downloads ?? [:]
    var pinned: Checksum?
    if let checksum {
      guard let parsed = Checksum(checksum) else {
        throw Refusal("\(checksum) isn't a checksum: it's written sha256:<hex>")
      }
      pinned = parsed
    }
    let folder = temporary.appending(
      path: "downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
    let target = try Downloader.target(named: name, in: folder)
    if pinned == nil, let result = prefetched[url] {
      let fetched = try result.get()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: fetched.file, to: target)
      let got = try Checksum.ofSynchronously(target)
      // docs/building/layers.md § "What a source adds to a key" - the step adds the file
      // its key was worked out from, or fails.
      guard got.description == fetched.sha256 else {
        throw Refusal(
          "\(url) was fetched as \(fetched.sha256) for the step's key, but the file the step "
            + "was given is \(got.description)")
      }
      downloaded[url] = got
      return target
    }
    let got = try await downloader.download(
      url, checksum: pinned, mirrors: mirrors, to: target,
      scratch: temporary.appending(path: "cache-clones", directoryHint: .isDirectory))
    downloaded[url] = got
    return target
  }

  package func networkAccess() async throws {
    network = true
  }

  package nonisolated func work(_ label: String, _ body: @Sendable () async throws -> Void)
    async throws
  {
    try await body()
  }

  package func runProgram(
    _ executable: String, arguments: [String], environment: [String: String]
  ) async throws -> Int32 {
    try await runProgram(executable, arguments: arguments, environment: environment, timeout: nil)
  }

  package func runProgram(
    _ executable: String, arguments: [String], environment: [String: String], timeout: Double?
  ) async throws -> Int32 {
    // docs/wrappfile/states-and-signals.md § "Watching a process" - what a signal
    // armed with it reads of its output is written to files, as a started process's is.
    var onOutput = self.onOutput
    var outputFolder: URL?
    if let signals, signals.keepsOutput {
      let folder = (session?.folder ?? temporary).appending(
        path: "processes/\(place.number)", directoryHint: .isDirectory)
      let files = try ProcessOutputFiles(folder: folder)
      let forward = onOutput
      onOutput = { stream, line in
        files.write(stream, line)
        forward(stream, line)
      }
      outputFolder = folder
    }
    return try await ProgramRunner.run(
      executable, arguments: arguments, environment: environment, workingDirectory: contents,
      sandbox: await sandbox(temporary: temporary), containment: containment, timeout: timeout,
      signals: signals, outputFolder: outputFolder, onWarning: onWarning, onOutput: onOutput)
  }

  /// The step's sandbox (docs/isolation.md § "RUN's sandbox"): the app's whole tree may be
  /// written, `..` from Contents/ being its top level, and its temporary folder; it may
  /// read and run what the build may read outside the app (its allowed paths, and what it
  /// declared; `*` allows any path) and the programs it uses.
  /// What its mounts link to outside the tree, a store's folder, may be written too
  /// (docs/wrappfile/stores.md § "Stores" - what the step changes there it changes in the
  /// store).
  private func sandbox(temporary: URL) async -> SandboxProfile {
    let allowed =
      access.allowsAnyPath
      ? [URL(fileURLWithPath: "/")]
      : access.paths.map { URL(fileURLWithPath: $0) }
    let outside = placedOutside + (await mounts?.outside ?? [])
    return SandboxProfile(
      readWrite: [contents.deletingLastPathComponent(), temporary] + outside,
      readOnly: reads + allowed + programPaths, network: network, exact: programLinks)
  }

  /// docs/isolation.md § "How one is resolved" - checked again when built, and a program
  /// in the tree, which an earlier step may have made, has its interpreter found now.
  package func usePrograms(_ names: [String]) async throws -> [String] {
    let resolver = ProgramResolver(
      searchPath: session?.searchPath ?? ProgramResolver.macOSFolders, access: access,
      tree: contents)
    var found: [ResolvedProgram] = []
    for name in names {
      do {
        guard let program = try resolver.resolve(name) else { continue }
        found.append(program)
        let allowed = program.allowed
        programPaths += allowed.paths.map { URL(fileURLWithPath: $0) }
        programLinks += allowed.exact.map { URL(fileURLWithPath: $0) }
      } catch {
        throw Refusal("\(name): \(error.message)")
      }
    }
    return resolver.stepSearchPath(programs: found)
  }

  /// docs/wrappfile/instructions.md § "START" - run as a RUN's command is, in a sandbox of
  /// its own, its profile fixed as it starts; ready once started.
  package func startProcess(
    _ executable: String, arguments: [String], environment: [String: String]
  ) async throws {
    guard let session else { throw Refusal("a process can't be started here") }
    let folder = session.folder.appending(
      path: "processes/\(place.number)", directoryHint: .isDirectory)
    let processTemporary = folder.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: processTemporary, withIntermediateDirectories: true)
    var environment = environment
    for key in ["HOME", "TMPDIR"] {
      environment[key] = processTemporary.path(percentEncoded: false)
    }
    let container = try Container(
      folder: folder.appending(path: "containment", directoryHint: .isDirectory))
    let profileFile = container.folder.appending(path: "sandbox.sb")
    try await sandbox(temporary: processTemporary).text(container: container)
      .write(to: profileFile, atomically: true, encoding: .utf8)
    let files = try ProcessOutputFiles(folder: folder)
    let name = place.asName
    let onProcessOutput = session.onProcessOutput
    let process = try SpawnedProcess.spawn(
      "/usr/bin/sandbox-exec",
      arguments: ["-f", profileFile.path(percentEncoded: false), executable] + arguments,
      environment: environment, workingDirectory: contents, suspended: signals != nil
    ) { stream, line in
      files.write(stream, line)
      onProcessOutput(name, stream, line)
    }
    // docs/wrappfile/processes-and-mounts.md § "What ends them" - a store a mount links to
    // stays locked until the process, which can write it, ends, even once it's unmounted.
    let mounts = self.mounts
    let held = await mounts?.holdLinkedLocks() ?? []
    let monitored = MonitoredProcess(
      name: name, pid: process.pid, path: executable, folder: folder,
      exitStatus: { process.exitStatus }, finished: { process.hasFinished })
    let signals = self.signals
    let started = StartedProcess(
      name: name, stage: place.stage, process: process, container: container,
      temporary: processTemporary, onWarning: onWarning,
      onEnd: {
        for lock in held { await mounts?.release(lock) }
        // docs/wrappfile/states-and-signals.md § "Watching a process" - its watchers are
        // read a last time, and what it armed is disarmed.
        await signals?.processEnded(monitored)
      })
    await session.processes.add(started)
    guard let signals else { return }
    // docs/wrappfile/states-and-signals.md § "Arming a signal" - what it arms is armed
    // with it; --ready-when waits for its signal before the next step starts.
    await signals.started(monitored)
    let table = session.processes
    await signals.stoppable(monitored) {
      if await table.remove(started) { await started.stop() }
    }
    // docs/wrappfile/states-and-signals.md § "Arming a signal" - what's armed with it is
    // armed as it starts: it was held until then, so a watcher misses nothing it writes.
    process.resume()
    let ready = await withTaskCancellationHandler {
      await signals.ready(monitored)
    } onCancel: {
      started.end()
    }
    if Task.isCancelled { throw CancellationError() }
    guard ready else {
      if await table.remove(started) { await started.stop() }
      throw Refusal(
        "the process ended before its --ready-when signal triggered, with status "
          + "\(process.exitStatus ?? -1)")
    }
  }

  /// docs/wrappfile/instructions.md § "STOP" - how it ended fails nothing.
  package func stopProcess(_ name: String) async throws {
    guard let process = await session?.processes.take(name) else {
      throw Refusal("no process named \(name) is alive here")
    }
    await process.stop()
  }

  /// docs/wrappfile/instructions.md § "WAIT" - fails as it does.
  package func waitForProcess(_ name: String) async throws -> Int32 {
    guard let process = await session?.processes.take(name) else {
      throw Refusal("no process named \(name) is alive here")
    }
    let status = await withTaskCancellationHandler {
      await process.wait()
    } onCancel: {
      process.end()
    }
    if Task.isCancelled { throw CancellationError() }
    return status
  }

  package nonisolated func refuse(_ message: String) -> any Error {
    Refusal(message)
  }

  package func recordApp(_ record: AppRecord) async throws {}

  package nonisolated func notYetSupported(_ what: String) -> any Error {
    Refusal("\(what) isn't supported yet")
  }

  package nonisolated func problem(_ check: String, _ message: String) -> any Error {
    Refusal(message)
  }

  package nonisolated func temporaryFolder() throws -> URL { temporary }

  /// docs/wrappfile/paths.md § "`stage://`" - a stage it names is built first.
  package nonisolated func stageContents(_ stage: String) throws -> URL {
    guard let contents = stages[stage] else {
      throw Refusal("the stage \(stage) hasn't been built before this step")
    }
    return contents
  }
}

/// Where a step is in its build.
package struct StepPlace: Sendable, Hashable {
  /// Its number in the run order, from 1.
  package var number: Int
  /// Its stage's place in the plan's stages.
  package var stage: Int
  /// Its line's `AS` name, for a `START`.
  package var asName: String?

  package init(number: Int = 0, stage: Int = 0, asName: String? = nil) {
    self.number = number
    self.stage = stage
    self.asName = asName
  }
}

/// A download no checksum pins, fetched while the build looked for a layer: the file, and
/// the hash its step's key holds (docs/building/layers.md § "What a source adds to a key").
package struct Prefetched: Sendable {
  package var file: URL
  package var sha256: String

  package init(file: URL, sha256: String) {
    self.file = file
    self.sha256 = sha256
  }
}

/// What registered handlers do of a step, as the build runs it.
package struct StepHandling: Sendable {
  /// Each path or URL a path scheme's handler downloads: given where to write what it got.
  package var downloads: [String: @Sendable (URL) async throws -> Void] = [:]
  /// Unpacks a level with the unpacker that handles it, or nil for wrappa's own: given the
  /// archive, the level, the path in it the level takes, and a `fetch` mount's URL.
  package var unpack: (@Sendable (URL, Int, String?, String?) async throws -> UnpackedByHandler?)?

  package init() {}
}
