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

  func run() async throws -> BuiltApp {
    let started = Date()
    emit(
      .buildStarted,
      ["format": "wrappa-events/1", "target": plan.target.map(JSONValue.string) ?? .null])
    do {
      let app = try await build()
      emit(
        .buildFinished,
        ["outcome": "succeeded", "duration": .number(Date().timeIntervalSince(started))])
      return BuiltApp(url: app, plan: plan)
    } catch {
      let outcome: JSONValue = error is CancellationError ? "cancelled" : "failed"
      emit(
        .buildFinished,
        ["outcome": outcome, "duration": .number(Date().timeIntervalSince(started))])
      throw error
    }
  }

  private func build() async throws -> URL {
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
    if let destination = request.destination,
      FileManager.default.fileExists(atPath: destination.url.path(percentEncoded: false))
    {
      throw WrappaError(
        code: .destinationTaken,
        summary:
          "\(destination.url.path(percentEncoded: false)) is already there: replacing an app comes with M3"
      )
    }
    let manager = FileManager.default
    let work = wrappa.configuration.caches.folder
      .appending(path: "staging/\(buildID)", directoryHint: .isDirectory)
    try manager.createDirectory(at: work, withIntermediateDirectories: true)
    // A step may leave folders read-only, so the work is made writable as it's removed.
    defer { try? AppTree.removeTree(work) }
    let appName = request.destination?.url.lastPathComponent ?? "\(plan.app.name ?? appID).app"
    let app = try await buildStages(work: work, appName: appName, appID: appID)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try Self.checkSpecialFiles(in: contents, stage: plan.stages.last?.name ?? "")
    let tree = AppTree(contents: contents)
    try checkLaunchProgram(in: contents)
    let icon = try placeIcon(in: contents, tree: tree)
    let (executable, launcherKeys, removedKeys) = try placeExecutable(in: contents, tree: tree)
    try writeLaunch(in: contents, tree: tree)
    try InfoPlist.write(
      to: try tree.placeable(contents.appending(path: "Info.plist")),
      keys: [
        "CFBundleIdentifier": appID,
        "CFBundleName": plan.app.name ?? app.deletingPathExtension().lastPathComponent,
        "CFBundleExecutable": executable,
        "CFBundlePackageType": "APPL",
        "CFBundleInfoDictionaryVersion": "6.0",
        "LSMinimumSystemVersion": "15.0",
        "CFBundleIconFile": icon.file,
        "WrappaPlanFormat": "wrappa-plan/1",
      ].merging(icon.name.map { ["CFBundleIconName": $0] } ?? [:]) { $1 }
        .merging(launcherKeys) { $1 }, removing: removedKeys)

    let identity: String
    switch request.signing {
    case .adHoc: identity = "ad hoc"
    case .identity(let name): identity = name
    }
    try checkLinks(in: app, tree: tree)
    emit(.signingStarted, ["identity": .string(identity)])
    try Signing.sign(
      app: app, entitlements: plan.app.entitlements, signing: request.signing,
      executable: "MacOS/\(executable)")
    emit(.signingFinished, ["identity": .string(identity)])

    guard let destination = request.destination else {
      // Without a destination, the app is left staged, outside the work folder.
      let staged = wrappa.configuration.caches.folder
        .appending(path: "staged/\(buildID)/\(appName)", directoryHint: .isDirectory)
      try manager.createDirectory(
        at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.moveItem(at: app, to: staged)
      return staged
    }
    try manager.createDirectory(
      at: destination.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try manager.moveItem(at: app, to: destination.url)
    emit(
      .installed, ["path": .string(destination.url.path(percentEncoded: false)), "replaced": false])
    return destination.url
  }

  func run(
    _ planned: PlannedStep, step: BuildEvent.Step, contents: URL, work: URL,
    stages: [String: URL], session: BuildSession, mounts: BuildMounts, stage: Int
  ) async throws {
    guard let instruction = CoreInstructions.named(planned.keyword) else {
      throw WrappaError(
        code: .stepFailed, summary: "\(step.label): no instruction \(planned.keyword)", step: step)
    }
    let temporary = work.appending(path: "tmp/\(step.number)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let lines = LastLines()
    let onEvent = self.onEvent
    let buildID = self.buildID
    // docs/wrappfile/input.md § "What it allows" - what an input names may be reached.
    var access = try wrappa.planningRequest(request).access
    access.paths += plan.inputAccess.paths
    access.requests += plan.inputAccess.requests
    let providers = wrappa.configuration.downloadProviders.map { provider in
      { @Sendable (checksum: Checksum) async throws -> URL? in
        try await provider.file(for: checksum)
      }
    }
    let onWarning = { @Sendable (message: String) in
      onEvent(
        BuildEvent(
          kind: .warning, build: buildID, time: Date(),
          fields: [
            "message": .string(message),
            "at": ["file": .string(step.at.file), "line": .number(Double(step.at.line))],
          ]))
    }
    let downloader = Downloader(
      cache: wrappa.configuration.downloadCache, providers: providers, access: access,
      userAgent: "wrappa/\(Wrappa.version)",
      onProgress: { url, received, total in
        onEvent(
          BuildEvent(
            kind: .downloadProgress, build: buildID, time: Date(),
            fields: [
              "url": .string(url), "received": .number(Double(received)),
              "total": total.map { .number(Double($0)) } ?? .null,
            ]))
      },
      onWarning: onWarning)
    let containment = work.appending(
      path: "containment/\(step.number)", directoryHint: .isDirectory)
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
      stageSources: planned.stageSources, onWarning: onWarning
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
      let made = try instruction.make(planned.use)
      do {
        try await made.body(context)
      } catch {
        await context.finish()
        throw error
      }
      await context.finish()
    } catch {
      throw failure(error, step: step, lastLines: lines.lines)
    }
  }

  /// What a step's failure fails the build with (docs/swift-api.md § "Failing").
  private func failure(_ error: any Error, step: BuildEvent.Step, lastLines: [String])
    -> WrappaError
  {
    switch error {
    case let timedOut as LockTimedOut:
      // lock-timed-out: the lock, its stores, its holder.
      let lock =
        timedOut.location.declaration.lock
        ?? StoreLockKey(
          key: timedOut.location.key, sharedBy: timedOut.location.declaration.sharedBy)
      let stores = plan.stores.filter { $0.lock == lock }.flatMap(\.names).sorted()
      return WrappaError(
        code: .lockTimedOut, summary: "\(step.label) failed: \(timedOut)", step: step,
        lock: .init(lock: lock, stores: stores, holder: timedOut.holder))
    case let exit as StepExit:
      return WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(exit)", step: step,
        exitCode: exit.status, lastLines: lastLines)
    case let error as WrappaError:
      return error
    case let failed as DownloadFailed:
      // Each URL, and why it failed.
      return WrappaError(
        code: .downloadFailed, summary: "\(step.label) failed: \(failed)", step: step,
        lastLines: lastLines,
        failures: failed.failures.map { .init(url: $0.url, reason: $0.reason) })
    default:
      return WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(error)", step: step,
        lastLines: lastLines)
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

  /// A symlink that leads out of the app fails the build, as signing would refuse it
  /// (docs/cli.md § "Signing"). A link inside the app is fine.
  private func checkLinks(in app: URL, tree: AppTree) throws {
    guard
      let enumerator = FileManager.default.enumerator(
        at: app, includingPropertiesForKeys: [.isSymbolicLinkKey])
    else { return }
    for case let url as URL in enumerator {
      guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true,
        let destination = try? FileManager.default.destinationOfSymbolicLink(
          atPath: url.path(percentEncoded: false))
      else { continue }
      let target =
        destination.hasPrefix("/")
        ? URL(fileURLWithPath: destination)
        : url.deletingLastPathComponent().appending(path: destination)
      let relative = url.path(percentEncoded: false).dropFirst(
        app.path(percentEncoded: false).count)
      do {
        _ = try tree.placeable(Access.realPath(target))
      } catch {
        throw WrappaError(
          code: .linkOutOfApp,
          summary: "the link \(relative) leads out of the app, to \(destination)",
          path: String(relative))
      }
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
  /// in, or wrappa's generic icon (docs/wrappfile/instructions.md § "APP").
  private func placeIcon(in contents: URL, tree: AppTree) throws -> (file: String, name: String?) {
    let resources = contents.appending(path: "Resources", directoryHint: .isDirectory)
    try tree.makeFolder(resources)
    if let icon = plan.app.icon {
      let from =
        icon.hasPrefix("/")
        ? URL(fileURLWithPath: icon) : try AppPath.resolve(AppPath.normalize(icon), in: contents)
      guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else {
        throw WrappaError.problems([
          Problem(
            check: "file-missing", message: "the app's icon \(icon) isn't there", location: nil)
        ])
      }
      if !icon.hasPrefix("/") {
        let normalized = try AppPath.normalize(icon)
        if normalized.hasPrefix("Resources/") {
          return (String(normalized.dropFirst("Resources/".count)), nil)
        }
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

/// The last lines a step wrote, for its failure.
final class LastLines: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [String] = []
  static let count = 20

  func append(_ line: String) {
    lock.withLock {
      kept.append(line)
      if kept.count > Self.count { kept.removeFirst(kept.count - Self.count) }
    }
  }

  var lines: [String] { lock.withLock { kept } }
}
