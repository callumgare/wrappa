import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

/// One build: the plan's steps run in a tree, what the plan records written into the
/// app, the app signed, and installed at its destination (docs/execution-model.md
/// § "The phases").
struct Builder {
  let wrappa: Wrappa
  let request: BuildRequest
  let plan: Plan
  /// Where its events go, and the runs as it reaches and ends them
  /// (docs/swift-api.md § "The builder's events").
  let events: EventSink
  let cursor: RunCursor
  /// The step running, whose run a watcher's trigger is on when it watches no process
  /// (docs/swift-api.md § "Triggers").
  let runningStep = Locked<Int?>(nil)

  /// The app's executable: wrappa's launcher, under this name in `MacOS/`.
  static let launcherName = "wrappa-launcher"

  init(wrappa: Wrappa, request: BuildRequest, plan: Plan, events: EventSink) {
    self.wrappa = wrappa
    self.request = request
    self.plan = plan
    self.events = events
    cursor = RunCursor(plan: plan, sink: events)
  }

  var buildID: String { events.buildID }

  /// Hands on an event made elsewhere, as the builder's.
  var onEvent: @Sendable (BuildEvent) -> Void {
    let events = self.events
    return { events.send($0) }
  }

  func emit(_ kind: BuildEvent.Kind, _ fields: [String: JSONValue] = [:]) {
    events.send(kind, fields)
  }

  /// The build, once it's planned: `build-planned`, its runs, signing and installing,
  /// then `build-finished`, whatever happens (docs/swift-api.md § "The builder's events").
  func run(started: Date) async throws -> StagedApp {
    // docs/swift-api.md § "The builder's events" - build-planned carries the plan's JSON,
    // as wrappa plan --format json prints it.
    emit(.buildPlanned, ["plan": await plannedJSON()])
    do {
      let app = try await build()
      emit(
        .buildFinished,
        [
          "outcome": "succeeded", "duration": .number(Date().timeIntervalSince(started)),
          "steps": cursor.stepCounts.json,
        ])
      return app
    } catch {
      let mapped = WrappaError.mapped(error, on: wrappa.configuration.cachesFolder)
      let cancelled = mapped is CancellationError
      // docs/swift-api.md § "Every start has its finish" - each block still open ends,
      // innermost first, then the build.
      cursor.endAll(cancelled ? "cancelled" : "failed")
      var fields: [String: JSONValue] = [
        "outcome": cancelled ? "cancelled" : "failed",
        "duration": .number(Date().timeIntervalSince(started)),
        "steps": cursor.stepCounts.json,
      ]
      if !cancelled { fields["error"] = Self.errorJSON(mapped) }
      emit(.buildFinished, fields)
      throw mapped
    }
  }

  /// The plan's JSON, as `wrappa plan --format json` prints it: its steps' layer keys and
  /// the space it needs worked out.
  private func plannedJSON() async -> JSONValue {
    var plan = self.plan
    let keys = wrappa.keyWorker(plan, request: request)
    await keys.workOut()
    keys.fill(&plan)
    plan.space = SpaceEstimate(
      plan: plan, caches: wrappa.configuration.cachesFolder,
      destination: request.destination.map { Installing.normalized($0.url) },
      downloads: wrappa.downloadFolders, layers: wrappa.layerStore
    ).estimate()
    return plan.json
  }

  /// An error as an event's `error` (docs/swift-api.md § "An error").
  static func errorJSON(_ error: any Error) -> JSONValue {
    if let error = error as? WrappaError { return error.json }
    return ["code": "step-failed", "message": .string("\(error)")]
  }

  private func build() async throws -> StagedApp {
    // With neither the caller's id nor APP --default-id, the build fails rather than name
    // an app by accident (docs/wrapp/instructions.md § "APP").
    guard let appID = plan.app.id else {
      throw WrappaError.problems([
        Problem(
          check: "no-app-id",
          message: "the app has no id: give it one with APP --default-id, or the build's app id",
          location: nil)
      ])
    }
    let destination = request.destination.map {
      BuildRequest.Destination(Installing.normalized($0.url), replacing: $0.replacing)
    }
    // docs/swift-api.md § "Describing a build" - the destination is checked before the
    // first step, so an app there with another id fails the build at once.
    if let destination {
      try Installing.check(destination.url, replacing: destination.replacing, appID: appID)
    }
    let manager = FileManager.default
    // docs/swift-api.md § "Staging" - beside the destination, hidden, or in the caches;
    // its index entry, written first, is its lock while the build lives.
    let places = StagingPlaces(caches: wrappa.configuration.cachesFolder)
    let folder =
      destination.map { StagingPlaces.beside($0.url, id: buildID) }
      ?? places.stagingFolder(buildID)
    let lock = try StagingLock(places: places, id: buildID, folder: folder)
    // The trees are built beside the layer cache, so restoring a layer is a clone.
    let work = places.work(buildID)
    // A step may leave folders read-only, so the work is made writable as it's removed.
    defer { try? AppTree.removeTree(work) }
    let appName = destination?.url.lastPathComponent ?? "\(plan.app.name ?? appID).app"
    let app: URL
    do {
      try manager.createDirectory(at: work, withIntermediateDirectories: true)
      app = try await finish(work: work, appName: appName, appID: appID)
      try Task.checkCancellation()
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
      try? AppTree.removeTree(folder)
      lock.release()
      throw error
    }
    // docs/swift-api.md § "The builder's events" - installing is the move beside the
    // destination (a copy, on another volume) and the rename into place.
    let installing = destination.map { startInstalling($0.url, from: work) }
    // Moved into staging: a rename on the same volume, or a copy to another.
    let staged = folder.appending(path: appName, directoryHint: .isDirectory)
    let stagedApp = StagedApp(
      plan: plan, buildID: buildID, lock: lock, folder: folder, app: staged)
    do {
      try manager.moveItem(at: app, to: staged)
    } catch {
      try? stagedApp.discardNow()
      // docs/swift-api.md § "Failing" - no-space names the volume that filled: staging's,
      // beside the destination, when the move is a copy to another volume.
      let mapped = WrappaError.mapped(error, on: folder)
      installing?.finished(mapped)
      throw mapped
    }
    guard let installing else { return stagedApp }
    guard let destination else { return stagedApp }
    // docs/swift-api.md § "Installing" - a build given a destination that fails at the
    // install removes its staging, leaving what was there as it was.
    do {
      try Task.checkCancellation()
      _ = try await offThePool {
        try stagedApp.installNow(at: destination.url, replacing: destination.replacing)
      }
    } catch {
      try? stagedApp.discardNow()
      installing.finished(error)
      throw error
    }
    installing.finished(nil)
    return stagedApp
  }

  /// `installing-started`: where the app goes, whether it's copied to another volume to
  /// get there, and whether an app is there (docs/swift-api.md § "The builder's events").
  private func startInstalling(_ destination: URL, from work: URL) -> Timed {
    let path = destination.path(percentEncoded: false)
    var there = stat()
    let replaced = lstat(path, &there) == 0
    var from = stat()
    var to = stat()
    let copies =
      stat(work.path(percentEncoded: false), &from) == 0
      && stat(destination.deletingLastPathComponent().path(percentEncoded: false), &to) == 0
      && from.st_dev != to.st_dev
    emit(
      .installingStarted,
      ["path": .string(path.trimmingSlash), "copies": .bool(copies), "replaced": .bool(replaced)])
    return Timed(events: events, finished: .installingFinished)
  }

  /// The app built, finished and signed in the work folder: the stages built, what the
  /// plan records written in, then signed (docs/cli.md § "Signing").
  private func finish(work: URL, appName: String, appID: String) async throws -> URL {
    let (app, stages) = try await buildStages(work: work, appName: appName, appID: appID)
    // docs/swift-api.md § "Every start has its finish" - every run reached ends before the
    // build goes on to sign.
    cursor.reachAll()
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try Self.checkSpecialFiles(in: contents, stage: plan.stages.last?.name ?? "")
    let tree = AppTree(contents: contents)
    try checkLaunchProgram(in: contents)
    let icon = try placeIcon(in: contents, tree: tree, stages: stages)
    let (executable, launcherKeys, removedKeys) = try placeExecutable(in: contents, tree: tree)
    try writeLaunch(in: contents, tree: tree)
    try placeHandlers(in: contents, tree: tree)
    // docs/wrapp/instructions.md § "APP" - only APP's keys and wrappa's own are
    // replaced; CFBundleIconName is removed whenever an icon is given.
    try InfoPlist.merge(
      into: try tree.placeable(contents.appending(path: "Info.plist")),
      replacing: [
        "CFBundleIdentifier": appID,
        "CFBundleName": plan.app.name ?? app.deletingPathExtension().lastPathComponent,
        "CFBundleExecutable": executable,
        "CFBundleIconFile": icon.file,
        "WrappaPlanFormat": "wrappa-plan/1",
      ].merging(icon.name.map { ["CFBundleIconName": $0] } ?? [:]) { $1 }
        .merging(launcherKeys) { $1 },
      removing: removedKeys + (icon.name == nil ? ["CFBundleIconName"] : []))

    let identity: String
    switch request.signing {
    case .adHoc: identity = "ad hoc"
    case .identity(let name): identity = name
    }
    try checkLinks(in: app)
    // docs/swift-api.md § "Building" - a cancelled build throws CancellationError, even
    // once its steps have all run.
    try Task.checkCancellation()
    emit(.signingStarted, ["identity": .string(identity)])
    let signingTimed = Timed(events: events, finished: .signingFinished)
    let (entitlements, signing) = (plan.app.entitlements, request.signing)
    do {
      try await offThePool {
        try Signing.sign(
          app: app, entitlements: entitlements, signing: signing,
          executable: "MacOS/\(executable)")
      }
      try Task.checkCancellation()
    } catch {
      signingTimed.finished(error)
      throw error
    }
    signingTimed.finished(nil)
    return app
  }

  func run(
    _ planned: PlannedStatement, step: BuildStep, contents: URL, work: URL,
    stages: [String: URL], session: BuildSession, mounts: BuildMounts, stage: Int,
    signals: (any StepSignals)? = nil, prefetched: [String: Result<Prefetched, any Error>] = [:],
    bus: SignalBus? = nil, lines given: LastLines? = nil, call: String? = nil,
    sharing shared: URL? = nil
  ) async throws {
    let instruction = CoreInstructions.named(planned.keyword)
    guard instruction != nil || planned.execute != nil else {
      throw WrappaError(
        code: .stepFailed, summary: "\(step.label): no instruction \(planned.keyword)", step: step)
    }
    // A call an execute step makes is part of its step, with a temporary folder of its own:
    // a call's call, by the path of its indexes (`0-1`).
    let place = call.map { "\(step.number)-call-\($0)" } ?? "\(step.number)"
    // A registered handler's steps share the temporary folder of the step they're part of
    // (docs/extensions/extension-points.md § "REGISTER UNPACKER").
    let temporary =
      shared ?? work.appending(path: "tmp/\(place)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    defer { if shared == nil { try? FileManager.default.removeItem(at: temporary) } }
    let lines = given ?? LastLines()
    let events = self.events
    let access = try stepAccess()
    let onWarning = warning(at: step.at, run: step.run)
    // docs/swift-api.md § "The builder's events" - a download's finish says how long
    // unpacking it took, so it's held until the step says, or ends.
    let downloads = StepDownloads(events: events, run: step.run)
    defer { downloads.flush() }
    let downloader = makeDownloader(access: access, at: step.at, run: step.run, held: downloads)
    let containment = work.appending(
      path: "containment/\(place)" + (shared == nil ? "" : "-\(UUID().uuidString)"),
      directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: containment) }
    let context = BuildStepContext(
      contents: contents, access: access, temporary: temporary, stages: stages,
      downloader: downloader, session: session,
      place: StepPlace(number: step.number, stage: stage, asName: planned.asName),
      containment: containment, mounts: mounts,
      stores: planned.stores.mapValues {
        BuildStore(key: $0.key, retention: $0.retention, sharedBy: $0.sharedBy, lock: $0.lock)
      },
      folder: planned.folder.map { URL(fileURLWithPath: $0, isDirectory: true) },
      stageSources: planned.stageSources, signals: signals, prefetched: prefetched,
      onWarning: onWarning, started: startedEvents(planned, step: step),
      onUnpacked: { downloads.unpacked($0) }
    ) {
      stream, line in
      lines.append(line)
      events.send(
        .output, BuildEvent.outputFields(run: step.run, stream: stream.rawValue, line: line))
    }
    let executePlace = ExecutePlace(
      step: step, contents: contents, work: work, stages: stages, session: session,
      mounts: mounts, stage: stage, bus: bus, prefetched: prefetched, call: call)
    if let handling = stepHandling(
      planned,
      at: HandlingPlace(
        execute: executePlace, context: context, temporary: temporary, lines: lines))
    {
      await context.handle(handling)
    }
    do {
      let body = try stepBody(
        planned, instruction: instruction, context: context,
        at: HandlingPlace(
          execute: executePlace, context: context, temporary: temporary, lines: lines))
      do {
        try await body()
      } catch {
        await context.finish()
        throw error
      }
      await context.finish()
    } catch let cancelled as CancellationError {
      // docs/swift-api.md § "Building" - a cancelled build throws CancellationError.
      throw cancelled
    } catch {
      throw failure(error, step: step, lastLines: lines.lines)
    }
  }

  /// A build fails when the program in the app its launch runs isn't there once it's
  /// built (docs/wrapp/instructions.md § "LAUNCH").
  private func checkLaunchProgram(in contents: URL) throws {
    guard let path = plan.launch?.program, !path.hasPrefix("/") else { return }
    try checkProgram(path, in: contents, for: "the app's launch")
  }

  /// A program in the app, which must be an executable file once the app is built.
  private func checkProgram(_ path: String, in contents: URL, for what: String) throws {
    let program = Access.realPath(try AppPath.resolve(path, in: contents))
    let values = try? program.resourceValues(forKeys: [.isRegularFileKey])
    guard values?.isRegularFile == true,
      FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false))
    else {
      throw WrappaError(
        code: .programMissing,
        summary:
          "\(what) runs \(path), which isn't an executable file in the app",
        path: path)
    }
  }

  /// Puts a file of wrappa's in the app, replacing a file there, never writing outside it.
  func place(_ source: URL, at target: URL, tree: AppTree) throws {
    try tree.makeFolder(target.deletingLastPathComponent())
    let place = try tree.placeable(target)
    if (try? FileManager.default.attributesOfItem(atPath: place.path(percentEncoded: false))) != nil
    {
      try tree.remove(place)
    }
    try FileManager.default.copyItem(at: source, to: place)
  }

  /// The app's icon: one in the app's `Resources/` used where it is, any other copied
  /// in, or wrappa's generic icon (docs/wrapp/instructions.md § "APP"); and the name
  /// `CFBundleIconName` gives, only for the generic icon, whose asset catalog has it.
  private func placeIcon(in contents: URL, tree: AppTree, stages: [String: URL]) throws -> (
    file: String, name: String?
  ) {
    let resources = contents.appending(path: "Resources", directoryHint: .isDirectory)
    try tree.makeFolder(resources)
    if let icon = plan.app.icon {
      let from: URL
      var inApp: String?
      if icon.hasPrefix("/") {
        from = URL(fileURLWithPath: icon)
      } else if let (stage, path) = StagePath.split(icon) {
        // docs/wrapp/paths.md § "`stage://`" - a path in another stage's tree.
        guard let stageTree = stages[stage] else {
          throw WrappaError(
            code: .stepFailed, summary: "the app's icon \(icon): its stage wasn't built")
        }
        from = try AppPath.resolve(AppPath.normalize(path), in: stageTree)
      } else {
        let normalized = try AppPath.normalize(icon)
        from = try AppPath.resolve(normalized, in: contents)
        inApp = normalized
      }
      guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else {
        throw WrappaError.problems([
          Problem(
            check: "file-missing", message: "the app's icon \(icon) isn't there", location: nil)
        ])
      }
      // docs/wrapp/instructions.md § "APP" - --icon-checksum: an icon that doesn't
      // match fails the build, with ADD --checksum's code.
      if let checksum = plan.app.iconChecksum {
        do {
          try FileChecksum.verify(Access.realPath(from), matches: checksum)
        } catch {
          throw WrappaError(
            code: .stepFailed,
            summary: "the app's icon \(icon) doesn't match its --icon-checksum: \(error)",
            path: icon)
        }
      }
      if let inApp, inApp.hasPrefix("Resources/") {
        return (String(inApp.dropFirst("Resources/".count)), nil)
      }
      try place(from, at: resources.appending(path: from.lastPathComponent), tree: tree)
      return (from.lastPathComponent, nil)
    }
    let generic = try LauncherResource.resourcesFolder(
      override: wrappa.configuration.resourceFolder
    )
    .appending(path: "GenericWrappIcon", directoryHint: .isDirectory)
    for file in ["GenericWrappIcon.icns", "Assets.car"] {
      try place(generic.appending(path: file), at: resources.appending(path: file), tree: tree)
    }
    return ("GenericWrappIcon", "GenericWrappIcon")
  }

  /// The app's executable, its name in `MacOS/`, and the `Info.plist` keys of wrappa's
  /// launcher to write and to remove (docs/wrapp/instructions.md § "APP"): with
  /// `--executable`, its program, and nothing of wrappa's launcher, even in a tree cloned
  /// from a wrappa-built app (`FROM <path>`); without it, wrappa's launcher.
  private func placeExecutable(in contents: URL, tree: AppTree) throws -> (
    executable: String, launcherKeys: [String: String], removedKeys: [String]
  ) {
    guard let program = plan.app.executable else {
      try placeLauncher(in: contents, tree: tree)
      return (Self.launcherName, ["WrappaLauncherRevision": plan.app.launcherRevision], [])
    }
    try checkProgram(program, in: contents, for: "APP --executable")
    let executable = String(program.dropFirst("MacOS/".count))
    if executable != Self.launcherName {
      let launcher = contents.appending(path: "MacOS/\(Self.launcherName)")
      var info = stat()
      if lstat(launcher.path(percentEncoded: false), &info) == 0 {
        try tree.remove(launcher)
      }
    }
    return (executable, [:], ["WrappaLauncherRevision"])
  }
}

/// Something the build started that has its finish whatever happens: signing, installing
/// (docs/swift-api.md § "Every start has its finish").
struct Timed {
  let events: EventSink
  let finished: BuildEvent.Kind
  let started = Date()

  /// Its finish: succeeded, or failed with its error, or cancelled.
  func finished(_ error: (any Error)?) {
    var fields: [String: JSONValue] = ["duration": .number(Date().timeIntervalSince(started))]
    switch error {
    case nil: fields["outcome"] = "succeeded"
    case is CancellationError?: fields["outcome"] = "cancelled"
    case let error?:
      fields["outcome"] = "failed"
      fields["error"] = Builder.errorJSON(error)
    }
    events.send(finished, fields)
  }
}
