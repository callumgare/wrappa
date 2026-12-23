import Foundation

/// The bottom of a terminal that `pretty` redraws: the rows of what's still running, beneath
/// the rows already final (docs/cli/build.md § "The table's layout"). A pure value: given the rows
/// each frame, it says what bytes take the screen from the last frame to this one, so it's
/// tested without a terminal.
///
/// A frame goes back up over the rows the last one drew (`ESC [ <n> F`), clears from there
/// down (`ESC [ J`), writes the rows that became final, each once, then the live rows again,
/// all inside synchronized output (DEC mode 2026), so a terminal that has it never shows one
/// half drawn. The cursor is hidden from the first frame until `end`.
struct LiveRegion: Equatable, Sendable {
  /// Synchronized output's start and end: a terminal without it ignores them.
  static let beginSynchronized = "\u{1B}[?2026h"
  static let endSynchronized = "\u{1B}[?2026l"
  static let hideCursor = "\u{1B}[?25l"
  static let showCursor = "\u{1B}[?25h"

  /// The live rows the last frame drew, as written, for the next to go back over.
  private(set) var lines: [String] = []
  /// The width they were drawn at.
  private(set) var width = 0
  /// Whether a frame has hidden the cursor and `end` hasn't shown it again.
  private(set) var cursorHidden = false

  /// The bytes that draw a frame: `finished` rows written for good, then `live` redrawn,
  /// for a terminal `width` columns wide and `height` rows high. Nil when there's nothing
  /// to write: nothing finished, and the live rows as the last frame drew them.
  ///
  /// Live rows taller than the terminal are clipped to its height, keeping the last
  /// (the running step's, and its output), so the next frame can still go back up to the
  /// first: a row the terminal scrolled away can't be redrawn.
  mutating func frame(finished: [String], live: [String], width: Int, height: Int) -> String? {
    let shown = Self.clipped(live, width: width, height: height)
    if finished.isEmpty, shown == lines, width == self.width || shown.isEmpty { return nil }
    var bytes = Self.beginSynchronized
    if !cursorHidden {
      bytes += Self.hideCursor
      cursorHidden = true
    }
    bytes += backOver(width: width, height: height)
    for line in finished + shown { bytes += line + "\n" }
    bytes += Self.endSynchronized
    lines = shown
    self.width = width
    return bytes
  }

  /// The last bytes: the live rows cleared, `finished` written for good, and the cursor
  /// shown again. Empty when nothing was ever drawn.
  mutating func end(finished: [String], width: Int, height: Int) -> String {
    guard cursorHidden || !finished.isEmpty || !lines.isEmpty else { return "" }
    var bytes = Self.beginSynchronized + backOver(width: width, height: height)
    for line in finished { bytes += line + "\n" }
    if cursorHidden { bytes += Self.showCursor }
    bytes += Self.endSynchronized
    lines = []
    cursorHidden = false
    return bytes
  }

  /// Up to the first row the last frame drew, and clear from it down; nothing when it drew
  /// none.
  ///
  /// A terminal that's narrowed reflows a row wider than it onto more rows (Terminal and
  /// iTerm2 both do), so the rows to go up are counted at the width it has now; never more
  /// than the screen holds above the cursor's row.
  private func backOver(width: Int, height: Int) -> String {
    let rows = min(lines.reduce(0) { $0 + Self.rows($1, width: width) }, max(height - 1, 0))
    return rows > 0 ? "\u{1B}[\(rows)F\u{1B}[J" : ""
  }

  /// The last of `lines` that fit above the cursor's row, which the frame ends on.
  static func clipped(_ lines: [String], width: Int, height: Int) -> [String] {
    var room = max(height - 1, 0)
    var kept: [String] = []
    for line in lines.reversed() {
      let rows = Self.rows(line, width: width)
      guard rows <= room else { break }
      kept.append(line)
      room -= rows
    }
    return kept.reversed()
  }

  /// How many of a terminal's rows a line takes, `width` columns wide: one, or more for a
  /// line the terminal wraps. Its characters are placed as a terminal places them: one that
  /// doesn't fit in what's left of a row (a wide one, at the last column) starts the next.
  static func rows(_ line: String, width: Int) -> Int {
    guard width > 0 else { return 1 }
    var rows = 1
    var column = 0
    for character in withoutEscapes(line) {
      let columns = DisplayWidth.of(character)
      guard columns > 0 else { continue }
      if column + columns > width {
        rows += 1
        column = 0
      }
      column += columns
    }
    return rows
  }

  /// The columns a written line shows: its escapes (colours, links) take none.
  static func visibleWidth(_ line: String) -> Int {
    DisplayWidth.of(withoutEscapes(line))
  }

  /// Where an escape sequence is read up to (ECMA-48).
  private enum Reading {
    case text
    /// After `ESC`, perhaps in its intermediates (0x20–0x2F).
    case escape
    /// In a CSI's parameters (0x30–0x3F).
    case parameters
    /// In a CSI's intermediates (0x20–0x2F), before its final byte (0x40–0x7E).
    case intermediates
    /// In an OSC's text, which ends at `BEL` or `ST` (`ESC \`).
    case command
    case commandEscape
  }

  /// A line without its escape sequences: CSI (`ESC [`, its parameters, intermediates and
  /// final byte), OSC (`ESC ]` to `BEL` or `ST`) and the other `ESC` sequences.
  static func withoutEscapes(_ line: String) -> String {
    guard line.utf8.contains(0x1B) else { return line }
    var reading = Reading.text
    var result = String.UnicodeScalarView()
    result.append(contentsOf: line.unicodeScalars.filter { read($0.value, &reading) })
    return String(result)
  }

  /// Reads one scalar: whether it's text, and where the escape it's in is read up to.
  private static func read(_ value: UInt32, _ reading: inout Reading) -> Bool {
    switch reading {
    case .text:
      guard value == 0x1B else { return true }
      reading = .escape
    case .escape:
      switch value {
      case 0x5B: reading = .parameters
      case 0x5D: reading = .command
      case 0x20...0x2F: break
      default: reading = .text
      }
    case .parameters, .intermediates:
      return readControlSequence(value, &reading)
    case .command:
      if value == 0x07 { reading = .text } else if value == 0x1B { reading = .commandEscape }
    case .commandEscape:
      reading = value == 0x5C ? .text : .command
    }
    return false
  }

  /// Reads one scalar of a CSI, after its `ESC [`.
  private static func readControlSequence(_ value: UInt32, _ reading: inout Reading) -> Bool {
    switch value {
    case 0x30...0x3F where reading == .parameters: return false
    case 0x20...0x2F:
      reading = .intermediates
      return false
    case 0x40...0x7E:
      reading = .text
      return false
    default:
      // Not a CSI's: the sequence ends, and what ended it is read afresh.
      reading = .text
      return read(value, &reading)
    }
  }
}
