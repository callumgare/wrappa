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
  let buildID: String
  let onEvent: @Sendable (BuildEvent) -> Void

  /// The app's executable: wrappa's launcher, under this name in `MacOS/`.
  static let launcherName = "wrappa-launcher"

  func emit(_ kind: BuildEvent.Kind, _ fields: [String: JSONValue] = [:]) {
    onEvent(BuildEvent(kind: kind, build: buildID, time: Date(), fields: fields))
  }

  func run() async throws -> StagedApp {
    let started = Date()
    emit(
      .buildStarted,
      ["format": "wrappa-events/1", "target": plan.target.map(JSONValue.string) ?? .null])
    // docs/wrappfile/states-and-signals.md § "The builder's events" - the plan's warnings
    // come right after build-started, before the first stage starts.
    for warning in plan.warnings {
      emit(
        .warning,
        [
          "message": .string(warning.message),
          "at": warning.location.map {
            ["file": .string($0.file), "line": .number(Double($0.line))]
          } ?? .null,
        ])
    }
    do {
      let app = try await build()
      emit(
        .buildFinished,
        ["outcome": "succeeded", "duration": .number(Date().timeIntervalSince(started))])
      return app
    } catch {
      let outcome: JSONValue = error is CancellationError ? "cancelled" : "failed"
      emit(
        .buildFinished,
        ["outcome": outcome, "duration": .number(Date().timeIntervalSince(started))])
      throw WrappaError.mapped(error, on: wrappa.configuration.cachesFolder)
    }
  }

  private func build() async throws -> StagedApp {
    // With neither the caller's id nor APP --default-id, the build fails rather than name
    // an app by accident (docs/wrappfile/instructions.md § "APP").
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
      throw WrappaError.mapped(error, on: folder)
    }
    guard let destination else { return stagedApp }
    // docs/swift-api.md § "Installing" - a build given a destination that fails at the
    // install removes its staging, leaving what was there as it was.
    let replaced: Bool
    do {
      try Task.checkCancellation()
      replaced = try await Self.offThePool {
        try stagedApp.installNow(at: destination.url, replacing: destination.replacing)
      }
    } catch {
      try? stagedApp.discardNow()
      throw error
    }
    emit(
      .installed,
      [
        "path": .string(destination.url.path(percentEncoded: false).trimmingSlash),
        "replaced": .bool(replaced),
      ])
    return stagedApp
  }

  /// The app built, finished and signed in the work folder: the stages built, what the
  /// plan records written in, then signed (docs/cli.md § "Signing").
  private func finish(work: URL, appName: String, appID: String) async throws -> URL {
    let (app, stages) = try await buildStages(work: work, appName: appName, appID: appID)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try Self.checkSpecialFiles(in: contents, stage: plan.stages.last?.name ?? "")
    let tree = AppTree(contents: contents)
    try checkLaunchProgram(in: contents)
    let icon = try placeIcon(in: contents, tree: tree, stages: stages)
    let (executable, launcherKeys, removedKeys) = try placeExecutable(in: contents, tree: tree)
    try writeLaunch(in: contents, tree: tree)
    try placeHandlers(in: contents, tree: tree)
    // docs/wrappfile/instructions.md § "APP" - only APP's keys and wrappa's own are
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
    let (entitlements, signing) = (plan.app.entitlements, request.signing)
    try await Self.offThePool {
      try Signing.sign(
        app: app, entitlements: entitlements, signing: signing,
        executable: "MacOS/\(executable)")
    }
    try Task.checkCancellation()
    emit(.signingFinished, ["identity": .string(identity)])
    return app
  }

  func run(
    _ planned: PlannedStep, step: BuildEvent.Step, contents: URL, work: URL,
    stages: [String: URL], session: BuildSession, mounts: BuildMounts, stage: Int,
    signals: (any StepSignals)? = nil, prefetched: [String: Result<Prefetched, any Error>] = [:],
    bus: SignalBus? = nil, lines given: LastLines? = nil, call: Int? = nil
  ) async throws {
    let instruction = CoreInstructions.named(planned.keyword)
    guard instruction != nil || planned.execute != nil else {
      throw WrappaError(
        code: .stepFailed, summary: "\(step.label): no instruction \(planned.keyword)", step: step)
    }
    // A call an execute step makes is part of its step, with a temporary folder of its own.
    let place = call.map { "\(step.number)-call-\($0)" } ?? "\(step.number)"
    let temporary = work.appending(path: "tmp/\(place)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let lines = given ?? LastLines()
    let onEvent = self.onEvent
    let buildID = self.buildID
    // docs/wrappfile/input.md § "What it allows" - what an input names may be reached.
    var access = try wrappa.planningRequest(request).access
    access.paths += plan.inputAccess.paths
    access.requests += plan.inputAccess.requests
    let onWarning = { @Sendable (message: String) in
      onEvent(
        BuildEvent(
          kind: .warning, build: buildID, time: Date(),
          fields: [
            "message": .string(message),
            "at": ["file": .string(step.at.file), "line": .number(Double(step.at.line))],
          ]))
    }
    let downloader = makeDownloader(access: access, at: step.at)
    let containment = work.appending(
      path: "containment/\(place)", directoryHint: .isDirectory)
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
      onWarning: onWarning
    ) {
      stream, line in
      lines.append(line)
      onEvent(
        BuildEvent(
          kind: .output, build: buildID, time: Date(),
          fields: [
            "source": ["step": step.json], "stream": .string(stream.rawValue),
            "line": .string(line),
          ]))
    }
    do {
      if let execute = planned.execute {
        do {
          try await runExecute(
            planned, execute, context: context, step: step, contents: contents, work: work,
            stages: stages, session: session, mounts: mounts, stage: stage, bus: bus,
            lines: lines)
        } catch {
          await context.finish()
          throw error
        }
        await context.finish()
        return
      }
      let made = try instruction!.make(planned.use)
      do {
        try await made.body(context)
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
  /// built (docs/wrappfile/instructions.md § "LAUNCH").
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
  private func place(_ source: URL, at target: URL, tree: AppTree) throws {
    try tree.makeFolder(target.deletingLastPathComponent())
    let place = try tree.placeable(target)
    if (try? FileManager.default.attributesOfItem(atPath: place.path(percentEncoded: false))) != nil
    {
      try tree.remove(place)
    }
    try FileManager.default.copyItem(at: source, to: place)
  }

  /// The app's icon: one in the app's `Resources/` used where it is, any other copied
  /// in, or wrappa's generic icon (docs/wrappfile/instructions.md § "APP"); and the name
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
        // docs/wrappfile/paths.md § "`stage://`" - a path in another stage's tree.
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
      // docs/wrappfile/instructions.md § "APP" - --icon-checksum: an icon that doesn't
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
  /// launcher to write and to remove (docs/wrappfile/instructions.md § "APP"): with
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

  /// wrappa's launcher, written fresh by every build
  /// (docs/wrappfile/instructions.md § "APP" - without `--executable`).
  private func placeLauncher(in contents: URL, tree: AppTree) throws {
    let launcher = try LauncherResource.locate(override: wrappa.configuration.resourceFolder)
    let target = contents.appending(path: "MacOS/\(Self.launcherName)")
    try place(launcher, at: target, tree: tree)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: try tree.placeable(target).path(percentEncoded: false))
  }

  /// Each handler a launch uses, copied into the app once, by the SHA-256 of the one file
  /// that runs, keeping its name, mode 755, where the launch's `handler` names it
  /// (docs/extensions/executable-handlers.md § "In a launch").
  private func placeHandlers(in contents: URL, tree: AppTree) throws {
    guard case .steps(let steps, _)? = plan.launch?.form else { return }
    var handlers: [String: PlannedHandler] = [:]
    func collect(_ steps: [PlannedStep]) {
      for step in steps {
        if let handler = step.handler, handler.implementation != nil {
          handlers[handler.program] = handler
        }
        collect(
          (step.body ?? []) + (step.branches ?? []).flatMap(\.body) + (step.codeSteps ?? [])
            + (step.execute?.calls ?? []))
      }
    }
    collect(steps)
    for (path, handler) in handlers.sorted(by: { $0.key < $1.key }) {
      let target = contents.appending(path: path)
      try place(handler.implementation!.program, at: target, tree: tree)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: try tree.placeable(target).path(percentEncoded: false))
    }
  }

  /// The launch, as `Resources/wrappa/launch.json` (docs/building/planning.md § "Its schema").
  private func writeLaunch(in contents: URL, tree: AppTree) throws {
    let folder = contents.appending(path: "Resources/wrappa", directoryHint: .isDirectory)
    try tree.makeFolder(folder)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let file = try tree.placeable(folder.appending(path: "launch.json"))
    if (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))) != nil
    {
      try tree.remove(file)
    }
    try encoder.encode(plan.launchJSON).write(to: file)
  }
}
