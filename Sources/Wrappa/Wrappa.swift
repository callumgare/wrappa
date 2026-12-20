import Foundation
import Synchronization
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaLauncherRevision
@_exported import WrappaPlanner
import WrappaValues

@_exported import struct WrappaCoreInstructions.Checksum
@_exported import struct WrappaCoreInstructions.ChecksumError
@_exported import enum WrappaExtensionKit.JSONValue
@_exported import struct WrappaSyntax.SourceLocation

/// wrappa: checking, planning and building `.wap` files into apps. One serves a process.
///
/// See docs/swift-api.md.
public final class Wrappa: Sendable {
  /// wrappa's version, recorded in each plan it makes.
  public static let version = "0.1.0"
  /// The builder's revision: a hash of the package's sources, which every layer key holds,
  /// so a build restores only layers a builder of the same revision kept
  /// (docs/building/layers.md § "Build layers").
  public static let builderRevision = BuilderRevision.value

  public let configuration: Configuration
  /// The layer cache's pruning that builds started in the background.
  let pruning = Mutex<[Task<Void, Never>]>([])
  /// Its executable handlers' processes and signatures.
  let handlers: HandlerHost

  /// Checks the configuration can work, and removes the staging builds that ended without
  /// removing theirs left: each whose lock is free (docs/swift-api.md § "Configuring").
  public convenience init(configuration: Configuration = Configuration()) throws {
    try self.init(configuration: configuration, handlerTimeLimits: .standard)
  }

  init(configuration: Configuration, handlerTimeLimits: HandlerHost.TimeLimits) throws {
    self.configuration = configuration
    let log = configuration.log
    handlers = HandlerHost(
      limits: handlerTimeLimits, inProcess: configuration.inProcess,
      coreEnvironment: configuration.coreModuleEnvironment
    ) {
      level, message in
      log?(LogEntry(build: nil, level: level, category: "handlers", message: message))
    }
    try Self.checkWritable(configuration.cachesFolder)
    StagingPlaces(caches: configuration.cachesFolder).removeAbandoned()
  }

  /// Fails with `invalid-request` for a caches folder that can't be written: the folder,
  /// or, when it isn't there yet, the nearest folder above it that is, which it would be
  /// made in (docs/swift-api.md § "Configuring" - `init` throws for a configuration that
  /// can't work, such as a cache folder that can't be written).
  static func checkWritable(_ caches: URL) throws {
    var existing = HostPath.normalized(caches)
    var isFolder: ObjCBool = false
    // Without a trailing slash, which a file's path would fail with.
    while !FileManager.default.fileExists(
      atPath: existing.path(percentEncoded: false).trimmingSlash, isDirectory: &isFolder),
      existing.pathComponents.count > 1
    {
      existing.deleteLastPathComponent()
    }
    let path = existing.path(percentEncoded: false).trimmingSlash
    let problem: String? =
      !isFolder.boolValue
      ? "\(path) isn't a folder"
      : access(path, W_OK | X_OK) != 0 ? "\(path) can't be written" : nil
    if let problem {
      throw WrappaError(
        code: .invalidRequest,
        summary:
          "the caches folder \(caches.path(percentEncoded: false)) can't be used: \(problem)")
    }
  }

  /// `wrappa lint`: checks a `.wap` file, all of it, and plans its target when nothing
  /// else is wrong, so a problem only a plan shows is found before a build
  /// (docs/swift-api.md § "Checking and planning", docs/cli.md § "What it checks").
  /// Problems are in the report, not thrown.
  public func lint(_ request: BuildRequest) async throws -> LintReport {
    try await handlers.operation { asking in
      let planning: PlanningRequest
      do {
        planning = try planningRequest(request, handlers: asking)
      } catch let error as WrappaError {
        return LintReport(problems: error.problems)
      }
      return await Planner.lint(planning)
    }
  }

  /// What a `.wap` file offers, needing no inputs: its targets, its inputs and the targets
  /// that may read each, and its signals with their data's schemas
  /// (docs/swift-api.md § "Checking and planning"). Binding reads modules and asks code
  /// instructions for their signatures, so it takes `access`.
  public func inspect(_ file: URL, access: BuildRequest.Access = .init()) async throws
    -> Inspection
  {
    var request = BuildRequest(file: file)
    request.access = access
    return try await handlers.operation { asking in
      let planning = try planningRequest(request, handlers: asking)
      do {
        return try await Planner.inspect(planning)
      } catch let error as PlanningFailed {
        throw WrappaError.problems(error.problems)
      }
    }
  }

  /// `wrappa plan`: what building a target would run, and what it records
  /// (docs/building/planning.md). Problems are thrown, as a `WrappaError` with the code
  /// `problems`.
  public func plan(_ request: BuildRequest) async throws -> Plan {
    var plan = try await planWithoutKeys(request)
    // docs/building/planning.md § "A step's run" - each step's layer key, or null when it's
    // worked out when built.
    let keys = keyWorker(plan, request: request)
    await keys.workOut()
    keys.fill(&plan)
    // docs/building/planning.md § "The space it needs" - by volume, a lower bound.
    plan.space = SpaceEstimate(
      plan: plan, caches: configuration.cachesFolder,
      destination: request.destination.map { Installing.normalized($0.url) },
      downloads: downloadFolders, layers: layerStore
    ).estimate()
    return plan
  }

  /// The folders the download cache looks in, as a plan reads them, making nothing.
  var downloadFolders: [URL] {
    switch configuration.caches {
    case .isolated(let folder): [folder.appending(path: "downloads", directoryHint: .isDirectory)]
    case .standard:
      [
        configuration.roots.sharedDownloads,
        configuration.roots.accountCaches.appending(path: "downloads", directoryHint: .isDirectory),
      ]
    }
  }

  /// The plan, its steps' layer keys not worked out yet.
  func planWithoutKeys(_ request: BuildRequest) async throws -> Plan {
    try await handlers.operation { asking in
      let planning = try planningRequest(request, handlers: asking)
      do {
        return try await Planner.plan(planning)
      } catch let error as PlanningFailed {
        throw WrappaError.problems(error.problems)
      }
    }
  }

  /// `wrappa build`: plans the target, builds it, signs the app and, given a
  /// destination, installs it there, reporting its events as they happen
  /// (docs/swift-api.md § "Building"), as wrappa-events/1 has them: `build-started`
  /// first, then `build-planned` with the plan's JSON, each run reached and ended by its id
  /// in that plan, and `build-finished` last, however the build ends. A failure throws a
  /// ``WrappaError`` with its place, when it has one, after `build-finished` carries it.
  @discardableResult
  public func build(
    _ request: BuildRequest, onEvent: @escaping @Sendable (BuildEvent) -> Void = { _ in }
  ) async throws -> StagedApp {
    try await build(request, onEvent: onEvent, onStepStarted: {})
  }

  /// A build, told too when it starts a step.
  func build(
    _ request: BuildRequest, onEvent: @escaping @Sendable (BuildEvent) -> Void,
    onStepStarted: @escaping @Sendable () -> Void
  ) async throws -> StagedApp {
    let outputEvents = request.outputEvents
    let events = EventSink(buildID: UUID().uuidString.lowercased()) { event in
      if outputEvents || event.kind != .output { onEvent(event) }
    }
    events.onStepStarted = onStepStarted
    let started = Date()
    // docs/swift-api.md § "The builder's events" - build-started comes first, before
    // planning.
    events.send(.buildStarted, Self.startedFields(request))
    let plan: Plan
    do {
      plan = try await planWithoutKeys(request)
    } catch {
      // docs/swift-api.md § "An error" - a planning failure has no plan: build-finished
      // follows build-started at once.
      let mapped = WrappaError.mapped(error, on: configuration.cachesFolder)
      let cancelled = mapped is CancellationError
      var fields: [String: JSONValue] = [
        "outcome": cancelled ? "cancelled" : "failed",
        "duration": .number(Date().timeIntervalSince(started)),
        "steps": RunCursor.Steps().json,
      ]
      if !cancelled { fields["error"] = Builder.errorJSON(mapped) }
      events.send(.buildFinished, fields)
      throw mapped
    }
    // docs/building/layers.md § "Build layers" - pruned after each build, in the
    // background, so a build never waits for it; never with the cache off.
    defer { if request.cache == .all { pruneInBackground() } }
    let builder = Builder(wrappa: self, request: request, plan: plan, events: events)
    return try await builder.run(started: started)
  }

  /// `build-started`'s fields: the format, wrappa's version and revision, the file as
  /// given, the target, the inputs given, the cache policy and the destination
  /// (docs/swift-api.md § "The builder's events").
  static func startedFields(_ request: BuildRequest) -> [String: JSONValue] {
    var inputs: [String: JSONValue] = [:]
    for (name, value) in request.inputs {
      switch value {
      case .text(let text): inputs[name] = .string(text)
      case .value(let value): inputs[name] = value
      case .hostRelativePath(let url): inputs[name] = .string(url.path(percentEncoded: false))
      case .url(let url): inputs[name] = .string(url.absoluteString)
      }
    }
    return [
      "format": "wrappa-events/1",
      "wrappa": ["version": .string(Wrappa.version), "revision": .string(BuilderRevision.value)],
      "file": .string(request.file.path(percentEncoded: false)),
      "target": request.target.map(JSONValue.string) ?? .null,
      "inputs": .object(inputs),
      "cache": request.cache == .all ? "all" : "off",
      "out": request.destination.map {
        .string(Installing.normalized($0.url).path(percentEncoded: false))
      } ?? .null,
    ]
  }

  /// `wrappa build` for a build that outlives the task that started it: its events, read
  /// by one consumer, its result, and the one way to cancel it
  /// (docs/swift-api.md § "Building").
  public func startBuild(_ request: BuildRequest) -> BuildHandle {
    let buffer = EventBuffer()
    let started = StartedFlag()
    let task = Task {
      defer { buffer.finish() }
      return try await self.build(
        request, onEvent: { buffer.append($0) }, onStepStarted: { started.set() })
    }
    return BuildHandle(task: task, events: BuildEvents(buffer: buffer), started: started)
  }

  /// `wrappa fmt`: a `.wap` file's text in the one style, and the lines it couldn't place
  /// (docs/cli.md § "The style"). A file that doesn't parse isn't formatted: its problems
  /// are thrown, as a `WrappaError` with the code `problems`.
  ///
  /// - Parameters:
  ///   - text: the `.wap` file's text.
  ///   - file: the file's name, which the notes' and problems' locations carry.
  ///   - access: what fmt may read to find a signature: a code instruction's program, or
  ///     a module the file uses. Until modules and programs are read, their lines are
  ///     kept as written, with a note.
  public func format(
    _ text: String, file: String = "app.wap", access: BuildRequest.Access = .init()
  ) async throws -> FormatResult {
    // docs/swift-api.md § "Checking and planning" - a relative path is from the current folder; the
    // file's folder is where a relative REGISTER or USE path is read from.
    let url = HostPath.normalized(URL(fileURLWithPath: file))
    var request = BuildRequest(file: url)
    request.access = access
    let planning = try planningRequest(request)
    do {
      return try await handlers.operation { asking in
        var planning = planning
        planning.handlers = asking
        return try await Formatter.format(text, file: file, request: planning)
      }
    } catch let error as FormatFailed {
      throw WrappaError.problems(error.problems)
    }
  }

  /// What works out a plan's layer keys (docs/building/layers.md). A plan only reads the
  /// hash cache and the interpreter record; a build writes them when it keeps layers.
  func keyWorker(
    _ plan: Plan, request: BuildRequest, session: String? = nil, building: Bool = false,
    fetch: ((String) async throws -> Fetched?)? = nil
  ) -> KeyWorker {
    var access = (try? planningRequest(request).access) ?? Access()
    access.paths += plan.inputAccess.paths
    let real = { (url: URL) in Access.realPath(url).path(percentEncoded: false) }
    // docs/building/layers.md § "What a source adds to a key" - an allowed path's hash
    // leaves out the `.wap` files (each step's text is in its key), the app being built,
    // wrappa's caches and every input's path (fingerprinted on its own). Apps wrappa
    // built and those being staged are left out wherever they are
    // (SourceHashing.isLeftOut), so a plan, with no destination, has the build's keys.
    let folder = Access.realPath(request.file).deletingLastPathComponent()
    var leavingOut: Set<String> = [
      real(request.file), real(configuration.cachesFolder),
      real(configuration.roots.sharedDownloads),
    ]
    for step in (plan.stages.flatMap(\.steps) + plan.buildEnd).flatMap(\.executed) {
      let file = step.at.file
      leavingOut.insert(
        real(file.hasPrefix("/") ? URL(fileURLWithPath: file) : folder.appending(path: file)))
    }
    for input in plan.inputAccess.paths where input != "*" {
      leavingOut.insert(real(URL(fileURLWithPath: input)))
    }
    if let destination = request.destination {
      leavingOut.insert(real(Installing.normalized(destination.url)))
    }
    return KeyWorker(
      plan: plan, caches: configuration.cachesFolder, roots: configuration.roots,
      resolver: ProgramResolver(searchPath: configuration.searchPath.folders, access: access),
      session: session, allowed: request.access.anyPath ? [] : request.access.paths.map(real),
      leavingOut: leavingOut, writesCaches: building && request.cache == .all,
      readsLayers: !building || request.cache == .all, fetch: fetch)
  }

  func planningRequest(_ request: BuildRequest, handlers asking: (any HandlerAsking)? = nil)
    throws -> PlanningRequest
  {
    var planning = PlanningRequest(
      // docs/wrapp/paths.md § "Paths given to wrappa" - each with every link followed, so a
      // plan is the same however its folder is reached.
      file: Access.realPath(request.file), target: request.target,
      access: Access(
        paths: request.access.paths.map { Access.realPathText($0) }
          + (request.access.anyPath ? ["*"] : []),
        requests: request.access.requests),
      appID: request.app.id,
      icon: request.app.icon.map { Access.realPathText($0) },
      mac: configuration.mac ?? Mac.this, launcherRevision: LauncherRevision.value,
      wrappaRevision: Wrappa.version, inputs: request.inputs.mapValues(\.given),
      searchPath: configuration.searchPath.folders)
    planning.text = request.text
    planning.handlers = asking
    planning.handlerCopies = handlers.copies
    planning.coreModules = configuration.includedCoreModules.mapValues(\.text)
    let cache = configuration.downloadCache
    let scratch = configuration.cachesFolder.appending(path: "tmp")
    planning.cachedFirstBytes = { text in
      guard let checksum = Checksum(text),
        let file = try? cache.find(checksum, scratch: scratch)
      else { return nil }
      // A clone made to check another account's file is the build's own, removed.
      defer {
        if file.path(percentEncoded: false).hasPrefix(scratch.path(percentEncoded: false)) {
          try? FileManager.default.removeItem(at: file)
        }
      }
      return UnpackerMatching.firstBytes(of: file)
    }
    return planning
  }
}

extension BuildRequest.InputValue {
  /// The value as planning reads it: a path absolute, a URL as its text
  /// (docs/swift-api.md § "Describing a build").
  var given: GivenInput {
    switch self {
    case .text(let text): .text(text)
    case .value(let value): .value(value)
    case .hostRelativePath(let url):
      .hostRelativePath(Access.realPathText(url))
    case .url(let url): .url(url.absoluteString)
    }
  }
}

extension Mac {
  /// The Mac wrappa is running on: its own architecture, not this process's, so a build
  /// under Rosetta on Apple silicon still reads `arm64`
  /// (docs/wrapp/value-expressions.md § "The Mac").
  static var this: Mac {
    Mac(
      arch: HostMac.arch, macos: HostMac.macos,
      home: FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false))
  }
}

extension Wrappa {
  /// Wrapp text's parts to colour, as wrappa colours them: in `wrappa build --reporter pretty`
  /// and its language server (docs/swift-api.md § "Highlighting").
  ///
  /// It reads the text alone: no file, module or handler, so it never runs a program.
  /// Text that doesn't parse is coloured as far as it does.
  ///
  /// - Parameters:
  ///   - text: a whole `.wap` file's text, or one statement's.
  ///   - mode: which of the two `text` is.
  /// - Returns: the text's spans, in order.
  public static func highlight(_ text: String, as mode: HighlightMode = .file) -> [HighlightSpan] {
    Highlighter.highlight(text, as: mode)
  }

  /// The syntax's problems and warnings in Wrapp text, as `lint` reports them, and no
  /// more: it reads the text alone, no file, module or handler, so it never runs a
  /// program (docs/swift-api.md § "Highlighting").
  ///
  /// - Parameters:
  ///   - text: a `.wap` file's text.
  ///   - file: the file's name, which the problems' locations carry.
  public static func lintSyntax(_ text: String, file: String = "app.wap") -> LintReport {
    Planner.lintSyntax(text, file: file)
  }
}
