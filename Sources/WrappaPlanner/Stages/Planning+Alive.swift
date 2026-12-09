import WrappaExtensionKit
import WrappaSyntax

/// What's alive along a stage as it's planned: its processes, newest first, and the names
/// started so far (docs/wrappfile/processes-and-mounts.md § "Known when planning").
struct AliveState {
  var alive: [AliveEntry] = []
  var started: Set<String> = []
  /// Whether an `IF` nothing decided came before, so what's alive isn't known (in `lint`,
  /// without an input it reads): nothing's reported as not alive after it.
  var unknown = false
}

extension Planning {
  /// A step's place among what's alive: what's alive beside it as it starts; a `START`
  /// adds its process, a `STOP` or `WAIT` ends one, which must be alive
  /// (docs/wrappfile/instructions.md § "STOP", § "WAIT", § "START" - a process is started
  /// once).
  mutating func track(_ step: inout PlannedStep, asName: String?) {
    step.alive = processes.alive
    switch step.keyword {
    case "START":
      step.asName = asName
      if let asName, !processes.started.insert(asName).inserted, !processes.unknown {
        problems.append(
          Problem(
            check: "started-twice",
            message: "START … AS \(asName): a process named \(asName) was started already "
              + "in this build, and a process is started once", location: step.at))
      }
      processes.alive.insert(
        AliveEntry(kind: .process, name: asName, at: step.at, via: step.via), at: 0)
    case "STOP", "WAIT":
      guard let name = step.arguments.first?.stringValue else { return }
      if let index = processes.alive.firstIndex(where: { $0.kind == .process && $0.name == name }) {
        processes.alive.remove(at: index)
      } else if !processes.unknown {
        let ended = processes.started.contains(name) ? "it has already ended" : "it wasn't started"
        problems.append(
          Problem(
            check: "not-alive",
            message: "\(step.keyword) \(name): no process named \(name) is alive here: \(ended)",
            location: step.at))
      }
    default:
      break
    }
  }

  /// docs/cli.md § "What it checks" - lint warns of a `RUN --mount` while a process is
  /// alive, as the process can reach a `bind` or `fetch` mount while it's in place
  /// (docs/wrappfile/instructions.md § "RUN").
  mutating func warnRunMount(_ use: InstructionUse, at location: SourceLocation) {
    guard use.options.contains(where: { $0.name == "mount" }),
      processes.alive.contains(where: { $0.kind == .process })
    else { return }
    warnings.append(
      Problem(
        check: "run-mount-while-alive",
        message: "RUN --mount while a process is alive: it can reach a bind or fetch mount "
          + "while it's in place", location: location))
  }

  /// docs/wrappfile/processes-and-mounts.md § "What ends them" - what's alive at a
  /// stage's end is stopped there, which is where an unnamed one is meant to end; for a
  /// named one, lint warns, at its `START`.
  mutating func warnAliveAtEnd() {
    for entry in processes.alive.reversed() {
      guard let name = entry.name else { continue }
      warnings.append(aliveAtEnd(name, at: entry.at))
    }
  }

  func aliveAtEnd(_ name: String, at location: SourceLocation) -> Problem {
    Problem(
      check: "alive-at-stage-end",
      message: "the process \(name) is still alive at its stage's end, where wrappa stops it: "
        + "STOP or WAIT it where it should end", location: location)
  }
}

extension Planning {
  /// For `lint`, which plans only its target: a named process no `STOP` or `WAIT` in its
  /// stage (or top level) names anywhere after its `START`, in any branch, is alive at its
  /// stage's end, warned of at its `START` whether or not the stage is planned
  /// (docs/wrappfile/processes-and-mounts.md § "What ends them").
  mutating func warnNeverEnded() {
    for file in program.files {
      let top = file.bound.nodes
      warnNeverEnded(in: top.filter { $0.syntax.keyword.uppercased() != "STAGE" })
      for stage in top where stage.syntax.keyword.uppercased() == "STAGE" {
        warnNeverEnded(in: stage.body ?? [])
      }
    }
  }

  private mutating func warnNeverEnded(in nodes: [BoundNode]) {
    var events: [(keyword: String, name: String, at: SourceLocation)] = []
    func walk(_ nodes: [BoundNode]) {
      for node in nodes {
        let keyword = node.syntax.keyword.uppercased()
        if keyword == "STAGE" || keyword == "LAUNCH" || keyword.hasPrefix("REGISTER") {
          continue
        }
        if keyword == "START", let name = node.syntax.asName?.literal {
          events.append((keyword, name, node.syntax.location))
        } else if keyword == "STOP" || keyword == "WAIT",
          let name = node.syntax.firstPlainWord?.literal
        {
          events.append((keyword, name, node.syntax.location))
        }
        walk(node.body ?? [])
        for branch in node.branches { walk(branch) }
      }
    }
    walk(nodes)
    for (index, event) in events.enumerated() where event.keyword == "START" {
      let ended = events[(index + 1)...].contains { $0.keyword != "START" && $0.name == event.name }
      if !ended { warnings.append(aliveAtEnd(event.name, at: event.at)) }
    }
  }
}
