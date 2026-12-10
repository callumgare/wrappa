import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime
import WrappaSyntax

/// Where a step's registered handlers do their part: the step, as `Builder.run` was given
/// it, its context, and its temporary folder, which they share.
struct HandlingPlace: Sendable {
  var execute: ExecutePlace
  var context: BuildStepContext
  var temporary: URL
  var lines: LastLines

  /// The step's temporary folder, as a plan's `/<step-temp>` stands for it.
  var stepTemp: String {
    let path = temporary.path(percentEncoded: false)
    return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
  }

  func filled(_ text: String) -> String {
    text.replacingOccurrences(of: PlannedHandling.stepTemp, with: stepTemp)
  }
}

// What registered handlers do of a step as it's built: a path scheme's download, written
// into the step's temporary folder and then wrappa's, and an unpacker's levels, each
// handed the archive there; an unpacker read only when built decided first.
// - docs/extensions/extension-points.md § "Downloading"
// - docs/extensions/extension-points.md § "REGISTER UNPACKER"
// - docs/extensions/extension-points.md § "Which one is used"
// - docs/extensions/executable-handlers.md § "Path schemes"
// - docs/extensions/executable-handlers.md § "Unpackers"
extension Builder {
  /// What the step's handlers do of it; nil when none takes part.
  func stepHandling(_ planned: PlannedStep, at place: HandlingPlace) -> StepHandling? {
    let unpacks =
      planned.handledBy.contains { $0.point == .unpacker }
      || (planned.candidates?.contains { !$0.levels.isEmpty } ?? false)
    let downloads = planned.handledBy.filter { $0.point == .pathScheme && $0.url != nil }
    guard unpacks || !downloads.isEmpty else { return nil }
    var handling = StepHandling()
    for download in downloads {
      handling.downloads[download.url!] = { file in
        do {
          try await self.schemeDownload(download, into: file, at: place)
        } catch let cancelled as CancellationError {
          throw cancelled
        } catch let failed as WrappaError {
          // The handler's own text, not the step's label again.
          throw ExecuteFailed(
            failed.summary.replacingOccurrences(
              of: "\(place.execute.step.label) failed: ", with: ""))
        }
      }
    }
    if unpacks {
      handling.unpack = { archive, level, _, mount in
        try await self.unpackLevel(planned, archive: archive, level: level, mount: mount, at: place)
      }
    }
    return handling
  }

  /// Runs a handler's steps, part of the step: in its tree, sharing its temporary folder.
  func runHandling(_ handling: PlannedHandling, at place: HandlingPlace) async throws {
    let at = place.execute
    for node in handling.steps.flatMap(\.runnable) {
      try await run(
        node.replacingStepTemp(with: place.stepTemp), step: at.step, contents: at.contents,
        work: at.work, stages: at.stages, session: at.session, mounts: at.mounts,
        stage: at.stage, prefetched: at.prefetched, bus: at.bus, lines: place.lines,
        sharing: place.temporary)
    }
  }

  // MARK: Path schemes

  /// A registered scheme's download: its block's steps, writing the file where it's given,
  /// or its program's `download`, answering the file it wrote in its temporary folder;
  /// either a file in the step's temporary folder, moved to where wrappa takes it from.
  func schemeDownload(_ handling: PlannedHandling, into file: URL, at place: HandlingPlace)
    async throws
  {
    guard let url = handling.url else { return }
    guard let implementation = handling.handler?.implementation else {
      guard handling.handler == nil, let destination = handling.destination else {
        throw ExecuteFailed("the path scheme \(handling.by)'s handler wasn't read")
      }
      let written = URL(fileURLWithPath: place.filled(destination))
      try FileManager.default.createDirectory(
        at: written.deletingLastPathComponent(), withIntermediateDirectories: true)
      try await runHandling(handling, at: place)
      try Self.handlerFile(written, in: place.temporary, by: handling.by, url: url)
      try FileManager.default.moveItem(at: written, to: file)
      return
    }
    try Self.checkUnchanged(implementation.program, sha256: handling.handler?.sha256)
    let scheme = String(url[..<(url.range(of: "://")?.lowerBound ?? url.endIndex)])
    let folder = place.temporary.appending(
      path: "\(scheme)-download-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let needs = handling.needs ?? [:]
    let access = await place.context.access
    // docs/extensions/extension-protocol.md § "Resolving" - the download's network-access
    // need is allowed as any request is, pinned or not (clarified 2026-12-10).
    for item in needs["network-access"]?.arrayValue ?? [] {
      guard let allowed = item["url"]?.stringValue, access.allowsRequest(allowed) else {
        throw ExecuteFailed(
          "the path scheme \(handling.by) needs network access to "
            + "\(item["url"]?.stringValue ?? item.jsonText), which nothing allows "
            + "(--allow-net-req)")
      }
    }
    let answer = try await work(
      implementation,
      request: {
        var request = ExecuteRequest(
          name: scheme, phase: .build, input: .null, tree: place.execute.contents,
          temp: folder, granted: [:])
        request.provider = .pathScheme
        request.action = "download"
        request.path = url
        return request
      }(), needs: needs, named: "the path scheme \(handling.by)", at: place)
    guard let path = answer["path"]?.stringValue, path.hasPrefix("/") else {
      throw ExecuteFailed(
        "the path scheme \(handling.by) answered download of \(url) with no file: "
          + "\(answer.jsonText)")
    }
    let written = URL(fileURLWithPath: path)
    try Self.handlerFile(written, in: folder, by: handling.by, url: url)
    try FileManager.default.moveItem(at: written, to: file)
  }

  /// A file a handler wrote: a file of its own, not a link or a folder, inside the
  /// folder it was given, never leading out of it.
  static func handlerFile(_ file: URL, in folder: URL, by: String, url: String) throws {
    let real = Access.realPath(file)
    guard real.pathComponents.starts(with: Access.realPath(folder).pathComponents),
      real.pathComponents.count > Access.realPath(folder).pathComponents.count
    else {
      throw ExecuteFailed(
        "the path scheme \(by) wrote \(url) at \(file.path(percentEncoded: false)), outside "
          + "its temporary folder")
    }
    let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values?.isRegularFile == true, values?.isSymbolicLink != true else {
      throw ExecuteFailed(
        "the path scheme \(by) didn't write \(url) as a file at "
          + file.path(percentEncoded: false))
    }
  }

  /// A handler program's work, part of the step: under the step's sandbox, granted what
  /// it needs (only `fs-access` and `network-access`), answering nothing it asks for.
  func work(
    _ implementation: HandlerImplementation, request: ExecuteRequest, needs: JSONValue,
    named: String, at place: HandlingPlace
  ) async throws -> JSONValue {
    let (granted, made) = try await grant(
      needs, context: place.context, contents: place.execute.contents)
    var request = request
    request.granted = granted
    let sandbox = await place.context.handlerSandbox(
      own: implementation.own, exact: implementation.exact, network: made.network)
    let searchPath = try await place.context.usePrograms([])
    let environment = [
      "PATH": (implementation.pathFolders + made.searchPath + searchPath)
        .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        .joined(separator: ":"),
      "LANG": "en_US.UTF-8",
    ]
    let responder = ExecuteResponder(
      rules: ExecuteRules(
        calls: [], downloads: [], unlistedDownloads: false, signals: [:], process: false,
        ready: false),
      named: named, runCall: { _ in ["ok": false, "error": "it declared no calls"] },
      fetch: { path, _, _ in throw ExecuteFailed("\(path) wasn't declared as a download") },
      trigger: { _, _ in })
    let (step, onEvent, buildID, lines) = (place.execute.step, onEvent, buildID, place.lines)
    return try await ExecuteWork.run(
      implementation, request: request, sandbox: sandbox, environment: environment,
      responder: responder,
      output: { stream, line in
        lines.append(line)
        onEvent(
          BuildEvent(
            kind: .output, build: buildID, time: Date(),
            fields: [
              "source": ["step": step.json], "stream": .string(stream.rawValue),
              "line": .string(line),
            ]))
      }, helloTimeLimit: wrappa.handlers.limits.hello)
  }

  // MARK: Unpackers

  /// A level unpacked by the registered unpacker that handles it, chosen now if it's
  /// decided when built; nil for wrappa's own. It's handed the archive in the step's
  /// temporary folder, and must unpack something where it's told.
  func unpackLevel(
    _ planned: PlannedStep, archive: URL, level: Int, mount: String?, at place: HandlingPlace
  ) async throws -> UnpackedByHandler? {
    var found = planned.handledBy.first {
      $0.point == .unpacker && $0.level == level && $0.url == mount
    }
    if found == nil, mount == nil,
      planned.candidates?.contains(where: { $0.levels.contains(level) }) == true
    {
      found = try await decide(
        planned, level: level, archive: archive, stepTemp: place.stepTemp,
        at: place.execute.step.at)
    }
    guard let found, let source = found.source, let destination = found.destination else {
      return nil
    }
    let manager = FileManager.default
    let placed = URL(fileURLWithPath: place.filled(source))
    try manager.createDirectory(
      at: placed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? manager.removeItem(at: placed)
    try manager.copyItem(at: archive, to: placed)
    let into =
      found.intoDestination
      ? try AppPath.resolve(destination, in: place.execute.contents)
      : URL(fileURLWithPath: place.filled(destination), isDirectory: true)
    if !found.intoDestination {
      try manager.createDirectory(at: into, withIntermediateDirectories: true)
    }
    try await runHandling(found, at: place)
    // docs/extensions/extension-points.md § "REGISTER UNPACKER" - unpacking nothing fails
    // the step, naming the handler.
    var isFolder: ObjCBool = false
    let there = manager.fileExists(atPath: into.path(percentEncoded: false), isDirectory: &isFolder)
    let holds =
      there
      && (!isFolder.boolValue
        || !((try? manager.contentsOfDirectory(atPath: into.path(percentEncoded: false)))?
          .isEmpty ?? true))
    guard holds else { throw ExecuteFailed("the unpacker \(found.by) unpacked nothing") }
    if found.intoDestination { return .intoDestination }
    guard
      Access.realPath(into).pathComponents.starts(
        with: Access.realPath(place.temporary).pathComponents)
    else { throw ExecuteFailed("the unpacker \(found.by) unpacked outside the step's folder") }
    return .at(into)
  }

  /// The unpacker for a level decided when built, the archive now read: newest first,
  /// one whose extension its name ends with, whose magic its first bytes are, or whose
  /// program says it's its own; nil for wrappa's own. A chosen block's checks, kept from
  /// planning, fail the step now; a chosen program is asked `describe`.
  func decide(
    _ planned: PlannedStep, level: Int, archive: URL, stepTemp: String,
    at location: SourceLocation
  ) async throws -> PlannedHandling? {
    let name = archive.lastPathComponent
    let firstBytes = UnpackerMatching.firstBytes(of: archive) ?? []
    for candidate in planned.candidates ?? [] where candidate.levels.contains(level) {
      if candidate.by == "wrappa" { return nil }
      var chosen = candidate.matches(name: name)
      if !chosen && !candidate.magic.isEmpty {
        chosen = candidate.matches(firstBytes: firstBytes)
      } else if !chosen && !candidate.hasMatchers,
        let implementation = candidate.handler?
          .implementation
      {
        let answer = try await ask(
          implementation, action: "match",
          properties: [
            "file": .string(archive.path(percentEncoded: false)), "name": .string(name),
          ], by: candidate.by)
        chosen = answer["matches"] == true
      }
      guard chosen else { continue }
      return try await handling(candidate, level: level, stepTemp: stepTemp, at: location)
    }
    return nil
  }

  /// A chosen candidate's part in its level.
  private func handling(
    _ candidate: UnpackCandidate, level: Int, stepTemp: String, at location: SourceLocation
  ) async throws -> PlannedHandling {
    let values = candidate.values[level] ?? [:]
    let destination = values["destination"]?.stringValue ?? ""
    var steps: [PlannedStep]
    if let handler = candidate.handler {
      guard let implementation = handler.implementation else {
        throw ExecuteFailed("the unpacker \(candidate.by)'s handler wasn't read")
      }
      let filled = values.mapValues {
        $0.stringValue.map {
          JSONValue.string($0.replacingOccurrences(of: PlannedHandling.stepTemp, with: stepTemp))
        } ?? $0
      }
      let mac = wrappa.configuration.mac ?? Mac.this
      let answer = try await ask(
        implementation, action: "describe",
        properties: [
          "source": filled["source"] ?? .null, "destination": filled["destination"] ?? .null,
          "context": [
            "used-in": "build", "folder": candidate.folder.map(JSONValue.string) ?? .null,
            "platform": ["arch": .string(mac.arch), "macos": .string(mac.macos)],
            "states": [:], "alive": [],
          ],
        ], by: candidate.by)
      guard let answered = answer["steps"]?.arrayValue else {
        throw ExecuteFailed("the unpacker \(candidate.by)'s describe answered with no steps")
      }
      do {
        steps = try PlannedHandling.answeredWhenBuilt(answered, handler: handler, at: location)
      } catch {
        throw ExecuteFailed("the unpacker \(candidate.by): \(error)")
      }
    } else {
      // docs/extensions/extension-points.md § "Which one is used" - a block's checks fail
      // the step only when it's chosen.
      if let problems = candidate.problems[level], !problems.isEmpty {
        throw ExecuteFailed(
          "the unpacker \(candidate.by) was chosen for its archive: "
            + problems.joined(separator: "; "))
      }
      steps = candidate.steps[level] ?? []
    }
    var handling = PlannedHandling(
      point: .unpacker, by: candidate.by, handler: candidate.handler, steps: steps)
    handling.level = level
    handling.source = values["source"]?.stringValue
    handling.destination = destination
    handling.intoDestination = !destination.hasPrefix(PlannedHandling.stepTemp)
    return handling
  }

  /// A request to an unpacker's program in the build phase, its failure the step's.
  private func ask(
    _ implementation: HandlerImplementation, action: String, properties: [String: JSONValue],
    by: String
  ) async throws -> JSONValue {
    do {
      return try await wrappa.handlers.operation { handlers in
        try await handlers.ask(
          implementation, provider: .unpacker, action: action, phase: .build, name: nil,
          properties: properties)
      }
    } catch let failure as HandlerFailure {
      throw ExecuteFailed("the unpacker \(by): \(failure.message)")
    }
  }

  /// Decides the first level's unpacker before the step starts, where it's decided when
  /// built and the archive can be had: one fetched while looking for a layer, one a
  /// checksum pins (downloaded now into the download cache, where the step finds it), a
  /// file of the Mac's, or another stage's. The step is given it, so `step-started` names
  /// it.
  func decidedFirst(_ planned: PlannedStep, step: BuildEvent.Step, work: URL, built: BuiltStages)
    async throws -> PlannedStep
  {
    guard var candidates = planned.candidates,
      candidates.contains(where: { $0.levels.contains(0) }),
      let source = planned.arguments.first?.stringValue
    else { return planned }
    // A registered scheme's download is decided as the step gets it.
    if planned.handledBy.contains(where: { $0.point == .pathScheme && $0.url == source }) {
      return planned
    }
    let checksum = planned.options.first { $0.name == "checksum" }?.value?.stringValue
    let scratch = work.appending(
      path: "tmp/\(step.number)-decide", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let archive: URL
    if Add.isDownload(source) {
      if checksum == nil {
        guard let fetched = built.keys.fetched[source] else { return planned }
        archive = fetched.file
      } else {
        var access = try wrappa.planningRequest(request).access
        access.requests += plan.inputAccess.requests
        let downloader = makeDownloader(access: access, at: step.at)
        let mirrors = planned.options.filter { $0.name == "mirror" }.compactMap(
          \.value?
            .stringValue)
        let target = scratch.appending(path: RequestURL.name(of: source) ?? "download")
        try await downloader.download(
          source, checksum: Checksum(checksum!), mirrors: mirrors, to: target,
          scratch: scratch.appending(path: "cache-clones", directoryHint: .isDirectory))
        archive = target
      }
    } else if let (stage, inside) = StagePath.split(source) {
      guard let tree = built.byName(plan)[stage] else { return planned }
      archive = try AppPath.resolve(inside, in: tree)
    } else if source.hasPrefix("/") && StorePath.split(source) == nil {
      archive = URL(fileURLWithPath: source)
    } else {
      return planned
    }
    var decided = planned
    let stepTemp = work.appending(path: "tmp/\(step.number)").path(percentEncoded: false)
    if let handling = try await decide(
      planned, level: 0, archive: archive, stepTemp: stepTemp, at: step.at)
    {
      decided.handledBy.append(handling)
    }
    for index in candidates.indices { candidates[index].levels.remove(0) }
    decided.candidates = candidates
    return decided
  }
}
