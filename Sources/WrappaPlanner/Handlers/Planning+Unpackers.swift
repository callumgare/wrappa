import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// Which unpacker unpacks a level, as far as planning can tell.
private enum UnpackChoice {
  case wrappa
  case registration(Registration)
  /// Read only when built: the registrations that could match, newest first.
  case undecided([Registration])
}

// Registered unpackers, chosen for each level of an `ADD --unpack` while planning when the
// archive can be read, and planned where the step is.
// - docs/extensions/extension-points.md § "REGISTER UNPACKER"
// - docs/extensions/extension-points.md § "Which one is used"
// - docs/extensions/executable-handlers.md § "Unpackers"
extension Planning {
  /// An `ADD --unpack`'s unpackers: each level's, chosen and planned, or the candidates
  /// when it's decided when built; `unpacker` names the registered one that handles a
  /// level, the last if several do, or `wrappa`.
  mutating func planUnpacking(
    _ step: inout PlannedStep, use: InstructionUse, at location: SourceLocation
  ) async {
    step.unpacker = "wrappa"
    let registered = visibleRegistrations(.unpacker)
    // docs/extensions/executable-handlers.md § "When it's asked" - an unpacker has no
    // `lint` phase.
    guard !registered.isEmpty, !scope.lint,
      let source = use.arguments.first?.stringValue,
      let destination = use.arguments.dropFirst().first?.stringValue
    else { return }
    let levels: [String?] = use.options.filter { $0.name == "unpack" }.map {
      if case .string(let path)? = $0.value, !path.isEmpty { path } else { nil }
    }
    let checksum = use.options.first { $0.name == "checksum" }?.value?.stringValue
    let download = Add.isDownload(source) || step.handledBy.contains { $0.url == source }
    var firstBytes: [UInt8]?
    var file: URL?
    var name: String
    if download {
      name = RequestURL.name(of: source) ?? "download"
      firstBytes = checksum.flatMap { request.cachedFirstBytes?($0) }
    } else {
      name = URL(fileURLWithPath: source).lastPathComponent
      if StagePath.split(source) == nil && StorePath.split(source) == nil {
        file = URL(fileURLWithPath: source)
        firstBytes = file.flatMap(UnpackerMatching.firstBytes(of:))
      }
    }
    var chosen: [String] = []
    var undecided = false
    for (level, path) in levels.enumerated() {
      if level > 0 {
        // An archive inside another is read only once that's unpacked, when built.
        name = URL(fileURLWithPath: levels[level - 1] ?? "").lastPathComponent
        (firstBytes, file) = (nil, nil)
      }
      let whole = path == nil && level == levels.count - 1
      let values: [String: JSONValue] = [
        "source": .string("\(PlannedHandling.stepTemp)/archive-\(level)/\(name)"),
        "destination": .string(
          whole ? destination : "\(PlannedHandling.stepTemp)/unpacked-\(level)"),
      ]
      guard
        let choice = await choose(
          registered, name: name, firstBytes: firstBytes, file: file, at: location)
      else { return }
      switch choice {
      case .wrappa:
        chosen.append("wrappa")
      case .registration(let registration):
        guard
          var handling = await unpackHandling(
            registration, values: values, phase: .plan, at: location)
        else { return }
        handling.level = level
        handling.intoDestination = whole
        step.handledBy.append(handling)
        chosen.append(registration.by)
      case .undecided(let registrations):
        undecided = true
        var candidates = step.candidates ?? []
        for registration in registrations {
          var candidate =
            candidates.first { $0.by == registration.by }
            ?? UnpackCandidate(
              by: registration.by, extensions: registration.extensions,
              magic: registration.magic,
              handler: registration.implementation.map(Self.plannedHandler))
          candidate.levels.insert(level)
          // A block's steps are planned now, its checks kept for if it's chosen.
          if registration.isBlock {
            let (made, found) = await plannedBlock(registration, values: values)
            candidate.steps[level] = made
            candidate.problems[level] = found.map(\.message)
          } else {
            candidate.values[level] = values
            candidate.folder = Self.folderText(folder)
          }
          candidates.removeAll { $0.by == registration.by }
          candidates.append(candidate)
        }
        if !candidates.contains(where: { $0.by == "wrappa" }) {
          candidates.append(
            UnpackCandidate(by: "wrappa", extensions: [], magic: [], handler: nil))
        }
        // wrappa's own is always last.
        candidates.sort { ($0.by == "wrappa" ? 1 : 0) < ($1.by == "wrappa" ? 1 : 0) }
        step.candidates = candidates
      }
    }
    // docs/building/planning.md § "Its schema" - decided when built: no unpacker yet, and
    // no key until the archive is read.
    if undecided {
      step.unpacker = nil
      step.keyWorkedOutWhenBuilt = true
    } else {
      step.unpacker = chosen.last { $0 != "wrappa" } ?? "wrappa"
    }
  }

  /// The unpacker for one archive, newest first: one whose extension its name ends with,
  /// whose magic its first bytes are, or, with neither, whose program says it's its own;
  /// undecided when one needs its bytes and they can't be read yet; else wrappa's own.
  /// Nil when a program couldn't be asked, which is reported.
  private mutating func choose(
    _ registrations: [Registration], name: String, firstBytes: [UInt8]?, file: URL?,
    at location: SourceLocation
  ) async -> UnpackChoice? {
    for (index, registration) in registrations.enumerated() {
      if UnpackerMatching.matches(name: name, extensions: registration.extensions) {
        return .registration(registration)
      }
      let asks = registration.extensions.isEmpty && registration.magic.isEmpty
      guard !registration.magic.isEmpty || asks else { continue }
      guard let firstBytes, let file else {
        // Read when built: this and every later one that could match.
        let rest = registrations[index...].filter {
          !$0.magic.isEmpty || ($0.extensions.isEmpty && $0.magic.isEmpty)
            || UnpackerMatching.matches(name: name, extensions: $0.extensions)
        }
        return .undecided(Array(rest))
      }
      if !registration.magic.isEmpty {
        if UnpackerMatching.matches(firstBytes: firstBytes, magic: registration.magic) {
          return .registration(registration)
        }
        continue
      }
      guard let implementation = registration.implementation else { continue }
      guard
        let answer = await ask(
          implementation, provider: .unpacker, action: "match", phase: .plan, name: nil,
          properties: ["file": .string(file.path(percentEncoded: false)), "name": .string(name)],
          useName: "the unpacker \(registration.by)", at: location)
      else { return nil }
      if answer["matches"] == true { return .registration(registration) }
    }
    return .wrappa
  }

  /// A chosen unpacker's part in the step: a block's steps given `${handler.…}`, or its
  /// program's answer to `describe`, planned where the step is.
  mutating func unpackHandling(
    _ registration: Registration, values: [String: JSONValue], phase: ProtocolPhase,
    at location: SourceLocation
  ) async -> PlannedHandling? {
    guard let implementation = registration.implementation else {
      let (made, found) = await plannedBlock(registration, values: values)
      problems += found
      return PlannedHandling(point: .unpacker, by: registration.by, handler: nil, steps: made)
    }
    let useName = "the unpacker \(registration.by)"
    var context: [String: JSONValue] = [
      "used-in": "build",
      "stage": stage.map { .string(graph.stages[$0]!.display) } ?? .null,
      "folder": .string(Self.folderText(folder)),
      "platform": ["arch": .string(request.mac.arch), "macos": .string(request.mac.macos)],
      "states": .object(codeStates(file: registration.file)),
    ]
    context["alive"] = .array(codeAlive(""))
    guard
      let answer = await ask(
        implementation, provider: .unpacker, action: "describe", phase: phase, name: nil,
        properties: [
          "source": values["source"] ?? .null, "destination": values["destination"] ?? .null,
          "context": .object(context),
        ], useName: useName, at: location)
    else { return nil }
    guard case .array(let answered)? = answer["steps"] else {
      refuse(useName, "its describe answered with no steps", at: location)
      return nil
    }
    let handler = Self.plannedHandler(implementation)
    guard
      let made = await plannedAnswer(
        answered, registration: registration, handler: handler, useName: useName, at: location)
    else { return nil }
    return PlannedHandling(point: .unpacker, by: registration.by, handler: handler, steps: made)
  }

  /// A handler's answered steps, planned as a code instruction's are, as if written at
  /// the step, but kept apart from the stage's: part of the step.
  private mutating func plannedAnswer(
    _ answered: [JSONValue], registration: Registration, handler: PlannedHandler,
    useName: String, at location: SourceLocation
  ) async -> [PlannedStep]? {
    let definition = Definition(
      name: "", node: registration.node, file: registration.file, names: scope.names,
      params: registration.params)
    let saved = (steps, signals, processes)
    let problemsBefore = problems.count
    let outside = expansion
    steps = []
    expansion.uses.append(location)
    var values = CodeUseValues()
    for (index, step) in answered.enumerated() {
      if step["execute"] != nil {
        if var planned = await executeStep(
          step, useName: useName, handler: handler, values: &values, definition: definition)
        {
          planned.execute?.name = ""
          steps.append(planned)
        }
      } else if let bound = codeStep(
        step, index: index, of: useName, definition: definition, asName: nil)
      {
        await planNode(bound)
      }
    }
    expansion = outside
    let made = steps
    (steps, signals, processes) = saved
    return problems.count == problemsBefore ? made : nil
  }
}
