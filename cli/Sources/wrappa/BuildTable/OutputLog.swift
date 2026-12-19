import Foundation

/// What hangs from a run as it goes: the lines it writes, cleaned, and the triggers among
/// them, a run of one signal's collapsed into one line (docs/cli.md § "A step's output",
/// docs/cli.md § "Triggers in the table").
struct OutputLog: Equatable, Sendable {
  enum Line: Equatable, Sendable {
    case text(String)
    /// A signal's triggers with no output between them: how many, and the latest's data.
    case trigger(signal: String, data: String, count: Int)
    /// Something wrappa says among the lines, such as lines dropped.
    case note(String)

    var isTrigger: Bool {
      if case .trigger = self { true } else { false }
    }
  }

  /// What adding a line did.
  enum Change: Equatable {
    case added
    /// The last line, a run of one signal's triggers, counts one more.
    case updated
  }

  /// The lines kept: the last `limit`, or every one.
  private(set) var lines: [Line] = []
  /// How many lines came before those kept.
  private(set) var earlier = 0
  let limit: Int?

  init(limit: Int?) {
    self.limit = limit
  }

  var isEmpty: Bool { lines.isEmpty && earlier == 0 }
  var total: Int { lines.count + earlier }

  @discardableResult
  mutating func add(_ line: Line) -> Change {
    if case .trigger(let signal, let data, _) = line,
      case .trigger(signal, _, let count)? = lines.last
    {
      lines[lines.count - 1] = .trigger(signal: signal, data: data, count: count + 1)
      return .updated
    }
    lines.append(line)
    if let limit, lines.count > limit {
      lines.removeFirst(lines.count - limit)
      earlier += 1
    }
    return .added
  }

  /// The last `count` lines, and how many came before them.
  func last(_ count: Int) -> (lines: ArraySlice<Line>, earlier: Int) {
    let shown = lines.suffix(count)
    return (shown, earlier + lines.count - shown.count)
  }
}
