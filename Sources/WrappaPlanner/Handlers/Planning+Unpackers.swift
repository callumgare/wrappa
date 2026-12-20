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
    _ step: inout PlannedStatement, use: InstructionUse, at location: SourceLocation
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
        // docs/extensions/extension-protocol.md § "The planning sandbox" - a file only
        // its checksum pins is read (its first bytes, or by match) only once the
        // checksum is checked; one that doesn't match is left to the build, which fails
        // it.
        if let given = file, !access.allows(given),
          checksum.map({ (try? FileChecksum.verify(given, matches: $0)) == nil }) ?? true
        {
          file = nil
        }
        firstBytes = file.flatMap(UnpackerMatching.firstBytes(of:))
      }
    }
    var chosen: [String] = []
    var undecided = false
    var keyed: [JSONValue] = []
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
      keyed.append(await unpackKeyLevel(registered, name: name, values: values))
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
        handling.source = values["source"]?.stringValue
        handling.destination = values["destination"]?.stringValue
        step.handledBy.append(handling)
        chosen.append(registration.by)
      case .undecided(let registrations):
        undecided = true
        await addCandidates(registrations, level: level, values: values, to: &step)
      }
    }
    // docs/building/layers.md § "Build layers" - keyed on the unpackers that could, not
    // on which does, so it's the same key whether that's decided now or when built.
    step.unpackKey = .array(keyed)
    // docs/building/planning.md § "A step's run" - decided when built: no unpacker yet.
    if undecided {
      step.unpacker = nil
    } else {
      step.unpacker = chosen.last { $0 != "wrappa" } ?? "wrappa"
    }
  }

  /// The registrations that could unpack a level decided when built, added to the step's
  /// candidates, newest first and wrappa's own last: a block's steps planned now, its
  /// checks kept for if it's chosen.
  private mutating func addCandidates(
    _ registrations: [Registration], level: Int, values: [String: JSONValue],
    to step: inout PlannedStatement
  ) async {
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
      candidate.values[level] = values
      if registration.isBlock {
        let (made, found) = await plannedBlock(registration, values: values)
        candidate.steps[level] = made
        candidate.problems[level] = found.map(\.message)
      } else {
        candidate.folder = Self.folderText(folder)
        candidate.context = .object(unpackContext(registration))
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

  /// A `RUN`'s `fetch` mounts with `unpack`: each archive's registered unpacker, chosen
  /// by its name, or by its first bytes when the download cache holds it, and planned
  /// where the step is, unpacking into the step's temporary folder; the mount is placed
  /// from there. One that would be read only when built is left to wrappa's own.
  /// docs/extensions/extension-points.md § "REGISTER UNPACKER" - used for a `fetch` mount.
  mutating func planFetchUnpacking(
    _ step: inout PlannedStatement, use: InstructionUse, at location: SourceLocation
  ) async {
    let registered = visibleRegistrations(.unpacker)
    guard !registered.isEmpty, !scope.lint else { return }
    var fetches: [MountSpec] = []
    for option in use.options where option.name == "mount" {
      guard let value = option.value, let spec = try? MountSpec.parse(value) else { continue }
      if spec.kind == .fetch && spec.unpack != nil && spec.url != nil { fetches.append(spec) }
    }
    for (index, spec) in fetches.enumerated() {
      let url = spec.url!
      let name = RequestURL.name(of: url) ?? "download"
      let firstBytes = spec.sha256.flatMap { request.cachedFirstBytes?("sha256:\($0)") }
      let found = registered.first { registration in
        if UnpackerMatching.matches(name: name, extensions: registration.extensions) {
          return true
        }
        guard let firstBytes else { return false }
        return UnpackerMatching.matches(firstBytes: firstBytes, magic: registration.magic)
      }
      guard let found else { continue }
      let folder = "\(PlannedHandling.stepTemp)/fetch-\(index)"
      let values: [String: JSONValue] = [
        "source": .string("\(folder)/archive/\(name)"),
        "destination": .string("\(folder)/unpacked"),
      ]
      guard
        var handling = await unpackHandling(found, values: values, phase: .plan, at: location)
      else { continue }
      handling.url = url
      handling.level = 0
      handling.source = values["source"]?.stringValue
      handling.destination = values["destination"]?.stringValue
      step.handledBy.append(handling)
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
      // A download in the cache has its first bytes read, but no file to ask about.
      guard let firstBytes, file != nil || !registration.magic.isEmpty else {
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
      guard let implementation = registration.implementation, let file else { continue }
      guard
        let answer = await ask(
          implementation.reading(file), provider: .unpacker, action: "match", phase: .plan,
          name: nil,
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
    guard
      let answer = await ask(
        implementation, provider: .unpacker, action: "describe", phase: phase, name: nil,
        properties: [
          "source": values["source"] ?? .null, "destination": values["destination"] ?? .null,
          "context": .object(unpackContext(registration)),
        ], useName: useName, at: location)
    else { return nil }
    guard case .array(let answered)? = answer["statements"] else {
      refuse(useName, "its describe answered with no statements", at: location)
      return nil
    }
    let handler = Self.plannedHandler(implementation)
    guard
      let made = await plannedAnswer(
        answered, registration: registration, handler: handler, useName: useName, at: location)
    else { return nil }
    return PlannedHandling(point: .unpacker, by: registration.by, handler: handler, steps: made)
  }

  /// An unpacker's `describe` context: where the step is, and the states and what's alive
  /// as they stand (docs/extensions/extension-protocol.md § "The actions").
  func unpackContext(_ registration: Registration) -> [String: JSONValue] {
    [
      "used-in": "build",
      "stage": stage.map { .string(graph.stages[$0]!.display) } ?? .null,
      "folder": .string(Self.folderText(folder)),
      "platform": ["arch": .string(request.mac.arch), "macos": .string(request.mac.macos)],
      "states": .object(codeStates(file: registration.file)),
      "alive": .array(codeAlive("")),
    ]
  }

  /// A folder as a layer key holds it: from the `.wap` file's folder (`.` for that one), or
  /// in full when it's outside it (docs/building/layers.md § "Build layers").
  static func keyedFolder(_ folder: URL, root wapFile: URL) -> String {
    let inside = HostPath.normalized(folder).pathComponents
    let top = HostPath.normalized(wapFile.deletingLastPathComponent()).pathComponents
    guard inside.starts(with: top) else { return folderText(folder) }
    let rest = inside.dropFirst(top.count)
    return rest.isEmpty ? "." : rest.joined(separator: "/")
  }

  /// One level's part in its step's layer key: every unpacker that could unpack it, newest
  /// first (one matching by its first bytes, one asked, one whose extension its name ends
  /// with), each by how it matches and what it does if chosen: a program by its hash and
  /// the context it's asked in, a block by its steps. Which one does follows from those
  /// and the archive, which the key holds already, so it's the same key whether that's
  /// decided while planning or when built (docs/building/layers.md § "Build layers").
  private mutating func unpackKeyLevel(
    _ registrations: [Registration], name: String, values: [String: JSONValue]
  ) async -> JSONValue {
    var unpackers: [JSONValue] = []
    for registration in registrations
    where !registration.magic.isEmpty || registration.extensions.isEmpty
      || UnpackerMatching.matches(name: name, extensions: registration.extensions)
    {
      var entry: [String: JSONValue] = [
        "extensions": .array(registration.extensions.map(JSONValue.string)),
        "magic": .array(
          registration.magic.map { .string($0.map { String(format: "%02x", $0) }.joined()) }),
      ]
      if let implementation = registration.implementation {
        entry["handler"] = Self.plannedHandler(implementation).json
        // Its folder from the `.wap` file's, so the same project elsewhere keeps its layers.
        var context = unpackContext(registration)
        context["folder"] = .string(Self.keyedFolder(folder, root: request.file))
        entry["context"] = .object(context)
      } else {
        let (made, _) = await plannedBlock(registration, values: values)
        entry["steps"] = .array(made.map(\.keyNode))
      }
      unpackers.append(.object(entry))
    }
    return ["values": .object(values), "unpackers": .array(unpackers)]
  }

  /// A handler's answered steps, planned as a code instruction's are, as if written at
  /// the step, but kept apart from the stage's: part of the step.
  private mutating func plannedAnswer(
    _ answered: [JSONValue], registration: Registration, handler: PlannedHandler,
    useName: String, at location: SourceLocation
  ) async -> [PlannedStatement]? {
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
          planned.execute?.provider = .unpacker
          steps.append(planned)
        }
      } else if let bound = codeStep(
        step, index: index, of: useName, definition: definition, asName: nil)
      {
        // docs/building/planning.md § "The run order" - a handler's statements are part of
        // the step they take part in, with no runs.
        recorder.suspended += 1
        await planNode(bound)
        recorder.suspended -= 1
      }
    }
    expansion = outside
    let made = steps
    (steps, signals, processes) = saved
    return problems.count == problemsBefore ? made : nil
  }
}
