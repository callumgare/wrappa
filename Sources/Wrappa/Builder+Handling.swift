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
          // The handler's own text, not the step's label again; what a handler may not
          // learn kept apart.
          let label = "\(place.execute.step.label) failed: "
          throw ExecuteFailed(
            failed.summary.replacingOccurrences(of: label, with: ""),
            forHandler: failed.toldToHandler.replacingOccurrences(of: label, with: ""))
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

  /// What a step may reach: the build's rules, and what its inputs name
  /// (docs/wrappfile/input.md § "What it allows").
  func stepAccess() throws -> Access {
    var access = try wrappa.planningRequest(request).access
    access.paths += plan.inputAccess.paths
    access.requests += plan.inputAccess.requests
    return access
  }

  /// A step's warnings, as the builder's `warning` events at its line.
  func warning(at location: SourceLocation) -> @Sendable (String) -> Void {
    let (onEvent, buildID) = (self.onEvent, self.buildID)
    return { message in
      onEvent(
        BuildEvent(
          kind: .warning, build: buildID, time: Date(),
          fields: [
            "message": .string(message),
            "at": ["file": .string(location.file), "line": .number(Double(location.line))],
          ]))
    }
  }
}
