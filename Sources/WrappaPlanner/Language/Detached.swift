import WrappaCoreInstructions
import WrappaSyntax

// A `RUN --detach`, told from any other `RUN`: it starts a process that runs beside what
// follows, and isn't a step (docs/wrapp/instructions/run.md § "`RUN --detach`").

extension Node {
  /// Whether it's a `RUN --detach`, or a `RETURN` of one.
  package var isDetachedRun: Bool {
    guard let keyword = keywordWords.last(where: { !$0.hasPrefix("--") }), keyword == "RUN"
    else { return false }
    return items.contains { item in
      if case .option(let option) = item { option.name == Run.detachOption } else { false }
    }
  }

  /// Its keyword as messages name it: `RUN --detach` for one that is.
  package var namedKeyword: String {
    isDetachedRun ? "RUN --\(Run.detachOption)" : keyword.uppercased()
  }

  /// Whether its `AS` names a handle it makes itself: a `RUN --detach`'s process, or a
  /// `MOUNT`'s mount.
  package var isNamedByAS: Bool { isDetachedRun || keywordWords.last == "MOUNT" }
}

extension PlannedStatement {
  /// Whether it's a `RUN --detach`: a process started, not a step.
  package var isDetachedRun: Bool {
    keyword == "RUN" && options.contains { $0.name == Run.detachOption }
  }

  /// Its keyword as messages name it: `RUN --detach` for one that is.
  package var namedKeyword: String {
    isDetachedRun ? "RUN --\(Run.detachOption)" : keyword
  }
}
