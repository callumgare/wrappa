import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit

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
    let app = try await buildStages(work: work, appName: appName)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    let tree = AppTree(contents: contents)
    try checkLaunchProgram(in: contents)
    let icon = try placeIcon(in: contents, tree: tree)
    try placeLauncher(in: contents, tree: tree)
    try writeLaunch(in: contents, tree: tree)
    try InfoPlist.write(
      to: try tree.placeable(contents.appending(path: "Info.plist")),
      keys: [
        "CFBundleIdentifier": appID,
        "CFBundleName": plan.app.name ?? app.deletingPathExtension().lastPathComponent,
        "CFBundleExecutable": Self.launcherName,
        "CFBundlePackageType": "APPL",
        "CFBundleInfoDictionaryVersion": "6.0",
        "LSMinimumSystemVersion": "15.0",
        "CFBundleIconFile": icon.file,
        "WrappaLauncherRevision": plan.app.launcherRevision,
        "WrappaPlanFormat": "wrappa-plan/1",
      ].merging(icon.name.map { ["CFBundleIconName": $0] } ?? [:]) { $1 })

    let identity: String
    switch request.signing {
    case .adHoc: identity = "ad hoc"
    case .identity(let name): identity = name
    }
    try checkLinks(in: app, tree: tree)
    emit(.signingStarted, ["identity": .string(identity)])
    try Signing.sign(app: app, entitlements: plan.app.entitlements, signing: request.signing)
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

  /// Builds each stage in the plan's order, each in a tree of its own: empty, a clone of
  /// the stage it's built `FROM`, or a clone of the folder it's built from
  /// (docs/wrappfile/instructions.md § "STAGE"). The last is the target, whose tree is the
  /// app's. Cloning on APFS shares the files' blocks rather than copying them.
  private func buildStages(work: URL, appName: String) async throws -> URL {
    let manager = FileManager.default
    var trees: [String: URL] = [:]
    var app: URL?
    var number = 0
    for (index, stage) in plan.stages.enumerated() {
      let folder = work.appending(path: "stages/\(index)", directoryHint: .isDirectory)
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
      let built = folder.appending(path: appName, directoryHint: .isDirectory)
      let contents = built.appending(path: "Contents", directoryHint: .isDirectory)
      switch stage.from {
      case .stage(let parent)?:
        guard let tree = trees[parent] else {
          throw WrappaError(
            code: .stepFailed,
            summary: "the stage \(parent) wasn't built before \(stage.name ?? "")")
        }
        try manager.copyItem(at: tree.deletingLastPathComponent(), to: built)
      case .path(let path)?:
        try manager.createDirectory(at: built, withIntermediateDirectories: true)
        try manager.copyItem(at: URL(fileURLWithPath: path), to: contents)
      case nil:
        try manager.createDirectory(at: contents, withIntermediateDirectories: true)
      }
      try await runSteps(stage, in: contents, work: work, stages: trees, number: &number)
      if let name = stage.name { trees[name] = contents }
      app = built
    }
    guard let app else {
      throw WrappaError(code: .stepFailed, summary: "the plan has no stage to build")
    }
    return app
  }

  /// Runs a stage's steps, in the run order, in its tree.
  private func runSteps(
    _ stage: PlannedStage, in contents: URL, work: URL, stages: [String: URL], number: inout Int
  ) async throws {
    let stageName = stage.name.map(JSONValue.string) ?? .null
    emit(.stageStarted, ["stage": stageName])
    // A LAYER-HINT runs its body's steps in order (docs/wrappfile/instructions.md § "LAYER-HINT").
    let runnable = stage.steps.flatMap(\.runnable)
    for (position, planned) in runnable.enumerated() {
      number += 1
      let step = BuildEvent.Step(
        number: number, stage: stage.name, position: position + 1, of: runnable.count,
        keyword: planned.keyword, at: planned.at)
      emit(.stepStarted, ["step": step.json, "text": .string(planned.text)])
      let started = Date()
      do {
        try await run(planned, step: step, contents: contents, work: work, stages: stages)
      } catch {
        emit(
          .stepFinished,
          [
            "step": step.json, "outcome": "failed",
            "duration": .number(Date().timeIntervalSince(started)),
          ])
        emit(.stageFinished, ["stage": stageName, "outcome": "failed"])
        throw error
      }
      emit(
        .stepFinished,
        [
          "step": step.json, "outcome": "ran",
          "duration": .number(Date().timeIntervalSince(started)),
        ])
    }
    emit(.stageFinished, ["stage": stageName, "outcome": "built"])
  }

  private func run(
    _ planned: PlannedStep, step: BuildEvent.Step, contents: URL, work: URL,
    stages: [String: URL]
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
    let context = BuildStepContext(
      contents: contents, access: access, temporary: temporary, stages: stages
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
      try await made.body(context)
    } catch let exit as StepExit {
      throw WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(exit)", step: step,
        exitCode: exit.status, lastLines: lines.lines)
    } catch let error as WrappaError {
      throw error
    } catch {
      throw WrappaError(
        code: .stepFailed, summary: "\(step.label) failed: \(error)", step: step,
        lastLines: lines.lines)
    }
  }

  /// A build fails when the program in the app its launch runs isn't there once it's
  /// built (docs/wrappfile/instructions.md § "LAUNCH").
  private func checkLaunchProgram(in contents: URL) throws {
    guard let path = plan.launch?.program, !path.hasPrefix("/") else { return }
    let program = Access.realPath(try AppPath.resolve(path, in: contents))
    let values = try? program.resourceValues(forKeys: [.isRegularFileKey])
    guard values?.isRegularFile == true,
      FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false))
    else {
      throw WrappaError(
        code: .programMissing,
        summary:
          "the app's launch runs \(path), which isn't an executable file in the app",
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
