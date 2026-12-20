import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime
import WrappaSyntax

// Registered unpackers as a step's built: each level handed to the one that handles it,
// in the step's temporary folder, and one read only when built decided first.
// - docs/extensions/extension-points.md § "REGISTER UNPACKER"
// - docs/extensions/extension-points.md § "Which one is used"
// - docs/extensions/executable-handlers.md § "Unpackers"

/// The registered handlers chosen as a step runs, by name, for its `statement-ended`:
/// an unpacker of an archive inside another, or of one a registered scheme downloads,
/// which `statement-reached` can't name. Set for the task running a step.
/// See docs/swift-api.md § "The builder's events".
enum HandledAsItRan {
  @TaskLocal static var names: Locked<[String]>?
}

extension Builder {
  /// A level unpacked by the registered unpacker that handles it, chosen now if it's
  /// decided when built; nil for wrappa's own. It's handed the archive in the step's
  /// temporary folder, and must unpack something where it's told.
  func unpackLevel(
    _ planned: PlannedStatement, archive: URL, level: Int, mount: String?, at place: HandlingPlace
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
      // docs/swift-api.md § "The builder's events" - one chosen as the
      // step runs is named in its statement-ended.
      if let found { HandledAsItRan.names?.update { $0.append(found.by) } }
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
    _ planned: PlannedStatement, level: Int, archive: URL, named: String? = nil, stepTemp: String,
    at location: SourceLocation
  ) async throws -> PlannedHandling? {
    let name = named ?? archive.lastPathComponent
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
        // docs/extensions/extension-protocol.md § "The planning sandbox" - match reads
        // the archive it's given, here in the step's temporary folder.
        let answer = try await ask(
          implementation.reading(archive), action: "match",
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
    var steps: [PlannedStatement]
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
          // As the plan would have asked it, so it answers as it would have then.
          "context": candidate.context
            ?? [
              "used-in": "build", "folder": candidate.folder.map(JSONValue.string) ?? .null,
              "platform": ["arch": .string(mac.arch), "macos": .string(mac.macos)],
              "states": [:], "alive": [],
            ],
        ], by: candidate.by)
      guard let answered = answer["statements"]?.arrayValue else {
        throw ExecuteFailed("the unpacker \(candidate.by)'s describe answered with no steps")
      }
      do {
        // docs/extensions/extension-protocol.md § "What it needs" - checked as a plan
        // checks them, so nothing unchecked reaches its sandbox.
        guard let folder = candidate.folder else {
          throw ExecuteFailed("the unpacker \(candidate.by)'s folder wasn't planned")
        }
        steps = try PlannedHandling.answeredWhenBuilt(
          answered, handler: handler, access: try stepAccess(),
          folder: URL(fileURLWithPath: folder, isDirectory: true), at: location)
      } catch let problem as HandlerAnswerProblem {
        throw ExecuteFailed("the unpacker \(candidate.by): \(problem)")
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
  /// file of the Mac's, or another stage's. The step is given it, so `statement-reached` names
  /// it; what downloading the archive reports is held in `held` until then.
  func decidedFirst(
    _ planned: PlannedStatement, step: BuildStep, work: URL, built: BuiltStages,
    held: HeldEvents
  ) async throws -> PlannedStatement {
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
    var named: String?
    if Add.isDownload(source) {
      if checksum == nil {
        guard let fetched = built.keys.fetched[source] else { return planned }
        archive = fetched.file
      } else {
        // docs/swift-api.md § "Every run is in the plan" - an unpacker chosen while building
        // is part of its step, its archive's download the step's.
        // Its events are held until the step is reached, as it's decided first.
        let downloads = StepDownloads(events: held.sink, run: step.run)
        defer { downloads.flush() }
        let downloader = makeDownloader(
          access: try stepAccess(), at: step.at, run: step.run, held: downloads, to: held.sink)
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
      let found = try AppPath.resolve(inside, in: tree)
      // Read as that stage's file only: a link in its tree leading out of it is left to
      // the step, which refuses it, never read with wrappa's own access.
      let real = Access.realPath(found)
      guard real.pathComponents.starts(with: Access.realPath(tree).pathComponents) else {
        return planned
      }
      // docs/extensions/extension-points.md § "REGISTER UNPACKER" - matched by the name
      // it's written with, not the name of the file a link leads to.
      archive = real
      named = found.lastPathComponent
    } else if source.hasPrefix("/") && StorePath.split(source) == nil {
      archive = URL(fileURLWithPath: source)
      // docs/extensions/extension-protocol.md § "The planning sandbox" - one only its
      // checksum pins is given to match once that's checked; else the step decides, as
      // it fails the checksum first.
      if !(try stepAccess()).allows(archive),
        checksum.map({ (try? FileChecksum.verify(archive, matches: $0)) == nil }) ?? true
      {
        return planned
      }
    } else {
      return planned
    }
    var decided = planned
    let stepTemp = work.appending(path: "tmp/\(step.number)").path(percentEncoded: false)
    if let handling = try await decide(
      planned, level: 0, archive: archive, named: named, stepTemp: stepTemp, at: step.at)
    {
      decided.handledBy.append(handling)
    }
    for index in candidates.indices { candidates[index].levels.remove(0) }
    decided.candidates = candidates
    return decided
  }
}
