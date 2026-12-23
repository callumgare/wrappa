import Foundation

/// What hangs from a run as it goes: the lines it writes, cleaned, and the triggers among
/// them, a run of one signal's collapsed into one line (docs/cli/build.md § "A step's output",
/// docs/cli/build.md § "Triggers in the table").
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

  /// The longest a line is kept, in bytes of UTF-8, the rest cut with `…`: a program may
  /// write one without end.
  static let longestLine = 64 * 1024

  /// The lines kept, oldest first: the last `limit`, or every one. With a limit, a ring of
  /// that many, `start` its oldest.
  private var buffer: [Line] = []
  private var start = 0
  /// How many lines came before those kept.
  private(set) var earlier = 0
  let limit: Int?

  init(limit: Int?) {
    self.limit = limit
  }

  /// The lines kept, oldest first.
  var lines: [Line] {
    start == 0 ? buffer : Array(buffer[start...] + buffer[..<start])
  }

  /// The newest line kept.
  var last: Line? {
    buffer.isEmpty ? nil : buffer[(start + buffer.count - 1) % buffer.count]
  }

  var isEmpty: Bool { buffer.isEmpty && earlier == 0 }
  var total: Int { buffer.count + earlier }

  @discardableResult
  mutating func add(_ line: Line) -> Change {
    if case .trigger(let signal, let data, _) = line,
      case .trigger(signal, _, let count)? = last
    {
      buffer[(start + buffer.count - 1) % buffer.count] = .trigger(
        signal: signal, data: data, count: count + 1)
      return .updated
    }
    let line = Self.capped(line)
    if let limit, buffer.count >= limit {
      guard limit > 0 else {
        earlier += 1
        return .added
      }
      buffer[start] = line
      start = (start + 1) % limit
      earlier += 1
    } else {
      buffer.append(line)
    }
    return .added
  }

  /// A line cut to the longest kept.
  static func capped(_ line: Line) -> Line {
    guard case .text(let text) = line, text.utf8.count > longestLine else { return line }
    var cut = text.utf8.prefix(longestLine)
    // Not in the middle of a character.
    while !cut.isEmpty, String(cut) == nil { cut = cut.dropLast() }
    return .text((String(cut) ?? "") + "…")
  }

  /// The last `count` lines, and how many came before them.
  func last(_ count: Int) -> (lines: ArraySlice<Line>, earlier: Int) {
    let shown = lines.suffix(count)
    return (shown, earlier + buffer.count - shown.count)
  }
}
