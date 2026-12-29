import WrappaExtensionKit
import WrappaSyntax

/// What's alive along a stage as it's planned: its processes, newest first, and the names
/// started so far (docs/wrapp/processes-and-mounts.md § "Known when planning").
struct AliveState {
  var alive: [AliveEntry] = []
  var started: Set<String> = []
  /// The mount names mounted so far.
  var mounted: Set<String> = []
  /// The names whose `MOUNT` or `RUN --detach` failed to plan, reported there: an `UNMOUNT`,
  /// `STOP` or `WAIT` of one isn't reported again.
  var failedHandles: Set<String> = []
  /// Whether an `IF` nothing decided came before, so what's alive isn't known (in `lint`,
  /// without an input it reads): nothing's reported as not alive after it.
  var unknown = false
  /// Each mount of a registered type's removal, by its id, until it's described.
  var removals: [Int: MountRemoval] = [:]
  var nextRemoval = 0
  /// What an `UNMOUNT`, a `STOP` or a `WAIT` just took out of what's alive, to describe its
  /// mounts' removals.
  var ended: AliveEntry?
}

extension Planning {
  /// A step's place among what's alive: what's alive beside it as it starts; a
  /// `RUN --detach` adds its process, a `STOP` or `WAIT` ends one, which must be alive
  /// (docs/wrapp/instructions/stop.md § "STOP", docs/wrapp/instructions/wait.md § "WAIT").
  mutating func track(_ step: inout PlannedStatement, asName written: String?) {
    step.alive = processes.alive
    let asName = planNames(&step, asName: written)
    switch step.keyword {
    case "RUN":
      guard step.isDetachedRun else { return }
      step.asName = asName
      trackStarted(step, named: asName)
    case "STOP", "WAIT":
      guard let name = step.arguments.first?.stringValue else { return }
      if let index = processes.alive.firstIndex(where: { $0.kind == .process && $0.name == name }) {
        processes.ended = processes.alive.remove(at: index)
      } else if !processes.unknown && !processes.failedHandles.contains(name) {
        let ended = processes.started.contains(name) ? "it has already ended" : "it wasn't started"
        problems.append(
          Problem(
            check: "not-alive",
            message: "\(step.keyword) \(name): no process named \(name) is alive here: \(ended)",
            location: step.at))
      }
    // docs/wrapp/instructions/mount.md § "MOUNT", docs/wrapp/instructions/unmount.md § "UNMOUNT" - a mount is in place until
    // its UNMOUNT, which must find it in place.
    case "MOUNT":
      step.asName = asName
      if let asName { processes.mounted.insert(asName) }
      var entry = AliveEntry(
        kind: .mount, name: asName, at: step.at, via: step.via, node: step.keyNode)
      entry.run = step.run
      // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - what it writes, which
      // a mount placed beside it mustn't.
      if let typed = step.handledBy.first(where: { $0.point == .mountType }) {
        entry.writes = typed.writes
        entry.target = typed.mountTarget
        entry.removals = [typed.removal].compactMap(\.self)
      } else if let spec = try? MountSpec.parse(step.use.mount) {
        entry.writes = Self.ownWrites(spec)
        entry.target = spec.target
      }
      processes.alive.insert(entry, at: 0)
    case "UNMOUNT":
      guard let name = step.arguments.first?.stringValue else { return }
      if let index = processes.alive.firstIndex(where: { $0.kind == .mount && $0.name == name }) {
        processes.ended = processes.alive.remove(at: index)
      } else if !processes.unknown && !processes.failedHandles.contains(name) {
        let ended =
          processes.mounted.contains(name) ? "it has already been unmounted" : "it wasn't mounted"
        problems.append(
          Problem(
            check: "not-alive",
            message: "UNMOUNT \(name): no mount named \(name) is in place here: \(ended)",
            location: step.at))
      }
    default:
      break
    }
  }

  /// docs/wrapp/instructions/run.md § "`RUN --detach`" - a process is started once.
  private mutating func trackStarted(_ step: PlannedStatement, named asName: String?) {
    if let asName, !processes.started.insert(asName).inserted, !processes.unknown {
      problems.append(
        Problem(
          check: "started-twice",
          message: "RUN --detach … AS \(asName): a process named \(asName) was started already "
            + "in this build, and a process is started once", location: step.at))
    }
    processes.alive.insert(processEntry(step, named: asName), at: 0)
  }

  /// A `RUN --detach`'s process as what's alive, with its `WITH`'s mounts, which are in place
  /// as long as it is (docs/wrapp/instructions/run.md § "`RUN --detach`").
  private func processEntry(_ step: PlannedStatement, named asName: String?) -> AliveEntry {
    var entry = AliveEntry(
      kind: .process, name: asName, at: step.at, via: step.via, node: step.keyNode)
    entry.run = step.run
    entry.runBy = step.handledBy.first { $0.point == .commandRunner }?.by
    for typed in step.handledBy where typed.point == .mountType {
      entry.mounts.append(typed.mountTarget)
      entry.writes += typed.writes
      if let removal = typed.removal { entry.removals.insert(removal, at: 0) }
    }
    for spec in mountSpecs(step.keyword, step.use) {
      entry.mounts.append(spec.target)
      entry.writes += Self.ownWrites(spec)
    }
    return entry
  }

  /// docs/cli/lint.md § "What it checks" - lint warns of a `RUN` with mounts while a process is
  /// alive, as the process can reach a `bind` or `fetch` mount while it's in place
  /// (docs/wrapp/instructions/run.md § "RUN").
  mutating func warnRunMount(_ use: InstructionUse, at location: SourceLocation) {
    guard use.options.contains(where: { $0.name == "mount" }),
      processes.alive.contains(where: { $0.kind == .process })
    else { return }
    warnings.append(
      Problem(
        check: "run-mount-while-alive",
        message: "this RUN mounts while a process is alive, which can reach a bind or fetch mount "
          + "while it's in place", location: location))
  }

  /// docs/wrapp/processes-and-mounts.md § "What ends them" - what's alive at a
  /// stage's end is stopped there, which is where an unnamed one is meant to end; for a
  /// named one, lint warns, at its `RUN --detach`.
  mutating func warnAliveAtEnd() {
    for entry in processes.alive.reversed() {
      guard let name = entry.name else { continue }
      warnings.append(aliveAtEnd(name, kind: entry.kind, at: entry.at))
    }
  }

  func aliveAtEnd(_ name: String, kind: AliveEntry.Kind, at location: SourceLocation) -> Problem {
    Problem(
      check: "alive-at-stage-end",
      message: kind == .process
        ? "the process \(name) is still alive at its stage's end, where wrappa stops it: "
          + "STOP or WAIT it where it should end"
        : "the mount \(name) is still in place at its stage's end, where wrappa removes it: "
          + "UNMOUNT it where it should end", location: location)
  }
}

extension Planning {
  /// For `lint`, which plans only its target: a named process no `STOP` or `WAIT` in its
  /// stage (or top level) names anywhere after its `RUN --detach`, in any branch, is alive at its
  /// stage's end, warned of at its `RUN --detach` whether or not the stage is planned
  /// (docs/wrapp/processes-and-mounts.md § "What ends them").
  mutating func warnNeverEnded() {
    for file in program.files {
      let top = file.bound.nodes
      warnNeverEnded(in: top.filter { $0.syntax.keyword.uppercased() != "STAGE" })
      for stage in top where stage.syntax.keyword.uppercased() == "STAGE" {
        warnNeverEnded(in: stage.body ?? [])
      }
    }
  }

  private mutating func warnNeverEnded(in nodes: [BoundStatement]) {
    var events: [(keyword: String, name: String, at: SourceLocation)] = []
    func walk(_ nodes: [BoundStatement]) {
      for node in nodes {
        let keyword = node.syntax.keyword.uppercased()
        if keyword == "STAGE" || keyword == "LAUNCH" || keyword.hasPrefix("REGISTER") {
          continue
        }
        if node.syntax.isNamedByAS, let name = node.syntax.asName?.literal {
          events.append((keyword, name, node.syntax.location))
        } else if keyword == "STOP" || keyword == "WAIT" || keyword == "UNMOUNT",
          let name = node.syntax.firstPlainWord?.literal
        {
          events.append((keyword, name, node.syntax.location))
        }
        walk(node.body ?? [])
        // A `WITH`'s mounts end with its command.
        guard node.syntax.raw == nil else { continue }
        for branch in node.branches { walk(branch) }
      }
    }
    walk(nodes)
    let ends = ["RUN": ["STOP", "WAIT"], "MOUNT": ["UNMOUNT"]]
    for (index, event) in events.enumerated() {
      guard let enders = ends[event.keyword] else { continue }
      let ended = events[(index + 1)...].contains {
        enders.contains($0.keyword) && $0.name == event.name
      }
      let kind: AliveEntry.Kind = event.keyword == "RUN" ? .process : .mount
      if !ended { warnings.append(aliveAtEnd(event.name, kind: kind, at: event.at)) }
    }
  }

  /// What's alive beside the use: each process its `as`, its command, and whether this handler
  /// runs it (`by-this-handler`: a use of this instruction started it, or this runner runs
  /// it), and each mount its `target`, null for one with none, in the order they were started
  /// or mounted (docs/extensions/protocol/actions.md § "The actions" - `alive`).
  func codeAlive(_ useName: String, runner: String? = nil) -> [JSONValue] {
    let mount = { (name: JSONValue, target: String?) -> JSONValue in
      ["as": name, "target": target.map(JSONValue.string) ?? .null]
    }
    return processes.alive.reversed().flatMap { entry -> [JSONValue] in
      let name = entry.name.map(JSONValue.string) ?? .null
      switch entry.kind {
      case .process:
        let argument = entry.node["arguments"]?.arrayValue?.first ?? .null
        let command =
          WrappaExtensionKit.RawCommand(json: argument).flatMap { try? $0.shellText() }
          .map(JSONValue.string) ?? argument
        let ours =
          runner.map { entry.runBy == $0 } ?? (!useName.isEmpty && entry.via.contains(useName))
        // Its WITH's mounts were placed before it started.
        return entry.mounts.map { mount(.null, $0) } + [
          ["as": name, "command": command, "by-this-handler": .bool(ours)]
        ]
      case .mount:
        return [mount(name, entry.target)]
      }
    }
  }
}
