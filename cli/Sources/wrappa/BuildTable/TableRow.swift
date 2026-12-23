import Foundation

/// A piece of a row's content: text in one style, perhaps a link, perhaps placed at a column.
struct TableSpan: Equatable, Sendable {
  /// What it says. Glyphs (`│`, `└`, `…`) are written in their Unicode form, and drawn in
  /// ASCII when the table is (`isGlyph`).
  var text: String
  /// Its SGR parameters (`3;2;36`), or none.
  var style: String = ""
  /// The column of the content it starts at, if it's placed: earlier text is padded to it.
  var column: Int?
  /// What it links to (OSC 8), where the table is coloured.
  var link: String?
  /// wrappa's own drawing, which ASCII replaces.
  var isGlyph = false
  /// Whether a checksum in it may be shortened: not in a failure's cap, nor a step's output.
  var mayShorten = true

  init(
    _ text: String, style: String = "", column: Int? = nil, link: String? = nil,
    isGlyph: Bool = false, mayShorten: Bool = true
  ) {
    self.text = text
    self.style = style
    self.column = column
    self.link = link
    self.isGlyph = isGlyph
    self.mayShorten = mayShorten
  }

  static func glyph(_ text: String, style: String = TableStyle.muted, column: Int? = nil)
    -> TableSpan
  {
    TableSpan(text, style: style, column: column, isGlyph: true)
  }
}

/// The table's colours, as SGR parameters (docs/cli/build.md § "Colour in the table").
enum TableStyle {
  static let muted = "2"
  static let bold = "1"
  /// What wrappa adds: values, labels and notes, in italic faint cyan.
  static let added = "3;2;36"
  /// What wrappa adds, on a muted row: its italics kept.
  static let addedMuted = "3;2"
  static let warning = "3;33"
  static let failure = "31"
  static let running = "33"
  static let failedStatus = "1;31"
  static let cancelled = "33"
  /// A cancelled build's outcome, in the footer: bold yellow.
  static let cancelledOutcome = "1;33"
  /// A trigger's signal's name: bold, in what wrappa adds' colour, or muted.
  static let signal = "1;3;2;36"
  static let signalMuted = "1;2;3"

  static func added(muted: Bool) -> String { muted ? addedMuted : added }
}

/// One row of `wrappa build`'s table: a status in its gutter and its content, or the header's
/// or footer's rule (docs/cli/build.md § "The table's layout").
struct TableRow: Equatable, Sendable {
  enum Status: Equatable, Sendable {
    case none
    /// `cached`, muted.
    case cached
    /// The time it took.
    case time(Double)
    /// A spinner and the time since then.
    case running(since: Date)
    case failed
    case cancelled
  }

  /// When its checksums are shortened (docs/cli/build.md § "Checksums in the table").
  enum Shortening: Equatable, Sendable {
    /// Always: compact.
    case always
    /// Only when the row wouldn't otherwise fit: full.
    case whenTooWide
    /// Never: debug.
    case never
  }

  var status: Status = .none
  /// Whether it's a rule's row, the header's or the footer's, which has no gutter: its spans
  /// start at the line's first column.
  var isRule = false
  var spans: [TableSpan] = []
  var shortening: Shortening = .whenTooWide
  /// Whether it's cut to the terminal's width: not a failure's cap, which is never shortened
  /// (docs/cli/build.md § "Failures in the table").
  var cuttable = true

  /// The gutter's width: the status column (9), a space, `│` and two spaces.
  static let gutter = 13
  static let statusWidth = 9

  /// The spinner's frames: one a tenth of a second (docs/cli/build.md § "The status column").
  static let spinner = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
  static let asciiSpinner = Array("|/-\\")

  /// The text the content shows, its styles and glyphs as written: for tests and widths.
  var text: String {
    var cells = ""
    var width = 0
    for span in spans {
      if let column = span.column, column > width {
        cells += String(repeating: " ", count: column - width)
        width = column
      }
      cells += span.text
      width += DisplayWidth.of(span.text)
    }
    return cells
  }
}

/// How a row is drawn: to a width or not, coloured or not, in ASCII or not.
struct TableDrawing: Equatable, Sendable {
  /// The terminal's width, or nil for none: `plain` never cuts a row.
  var width: Int?
  var colour: Bool
  var ascii: Bool

  init(width: Int? = nil, colour: Bool = false, ascii: Bool = false) {
    self.width = width
    self.colour = colour
    self.ascii = ascii
  }

  /// ASCII's stand-ins for wrappa's glyphs (docs/cli/build.md § "ASCII").
  static let asciiGlyphs: [Character: String] = [
    "│": "|", "╰": "-", "─": "-", "└": "^", "├": "+", "┬": "+", "┴": "+", "›": ">",
    "…": "...", "×": "x",
  ]
}

extension TableRow {
  /// A cell of a drawn row: one character and how it's drawn.
  private struct Cell {
    var character: Character
    var style: String
    var link: String?
    var mayShorten: Bool
  }

  /// The row as a line of text, without its newline: its gutter and its content, coloured
  /// and cut as `drawing` says, its spinner and running time as at `now`.
  func drawn(_ drawing: TableDrawing, now: Date = Date(timeIntervalSince1970: 0)) -> String {
    var segments = segments(drawing)
    let room = drawing.width.map { $0 - (isRule ? 0 : Self.gutter) }
    if shortening == .always
      || (shortening == .whenTooWide && room.map { width(segments) > $0 } == true)
    {
      segments = segments.map { shortened($0, drawing) }
    }
    var cells = segments.flatMap { $0 }
    if cuttable, let room, width([cells]) > room { cells = cut(cells, to: room, drawing) }
    let content = encoded(cells, colour: drawing.colour)
    if isRule { return content }
    let gutter = statusText(drawing, now: now) + " " + paint("│", TableStyle.muted, drawing)
    return cells.isEmpty ? gutter : gutter + "  " + content
  }

  /// The content as cells, in segments: a span placed at a column starts a segment of its
  /// own, so shortening a checksum before it never moves it.
  private func segments(_ drawing: TableDrawing) -> [[Cell]] {
    var segments: [[Cell]] = [[]]
    var width = 0
    for span in spans {
      if let column = span.column {
        if !segments[segments.count - 1].isEmpty { segments.append([]) }
        if column > width {
          segments[segments.count - 1] += Array(
            repeating: Cell(character: " ", style: "", link: nil, mayShorten: false),
            count: column - width)
          width = column
        }
      }
      for character in span.text {
        let shown: String
        if span.isGlyph, drawing.ascii, let ascii = TableDrawing.asciiGlyphs[character] {
          shown = ascii
        } else {
          shown = String(character)
        }
        for character in shown {
          segments[segments.count - 1].append(
            Cell(
              character: character, style: span.style, link: span.link, mayShorten: span.mayShorten)
          )
          width += DisplayWidth.of(character)
        }
      }
    }
    return segments
  }

  private func width(_ segments: [[Cell]]) -> Int {
    segments.reduce(0) { $0 + $1.reduce(0) { $0 + DisplayWidth.of($1.character) } }
  }

  /// A segment with its checksums shortened, where its cells allow it.
  private func shortened(_ cells: [Cell], _ drawing: TableDrawing) -> [Cell] {
    var cells = cells
    let ellipsis = drawing.ascii ? "..." : "…"
    for middle in TableText.checksumMiddles(cells.map(\.character)).reversed()
    where cells[middle].allSatisfy(\.mayShorten) {
      let template = cells[middle.lowerBound]
      cells.replaceSubrange(
        middle,
        with: ellipsis.map {
          Cell(character: $0, style: template.style, link: template.link, mayShorten: false)
        })
    }
    return cells
  }

  /// Cells cut to `room` columns, ending with `…`.
  private func cut(_ cells: [Cell], to room: Int, _ drawing: TableDrawing) -> [Cell] {
    let ellipsis = drawing.ascii ? "..." : "…"
    let keep = max(room - DisplayWidth.of(ellipsis), 0)
    var kept: [Cell] = []
    var width = 0
    for cell in cells {
      let next = DisplayWidth.of(cell.character)
      if width + next > keep { break }
      kept.append(cell)
      width += next
    }
    let style = kept.last?.style ?? ""
    return kept + ellipsis.map { Cell(character: $0, style: style, link: nil, mayShorten: false) }
  }

  /// Cells as text: each run of one style and link in its escapes, when coloured.
  private func encoded(_ cells: [Cell], colour: Bool) -> String {
    guard colour else { return String(cells.map(\.character)) }
    var result = ""
    var index = 0
    while index < cells.count {
      let start = cells[index]
      var end = index
      while end < cells.count, cells[end].style == start.style, cells[end].link == start.link {
        end += 1
      }
      var text = String(cells[index..<end].map(\.character))
      if !start.style.isEmpty { text = "\u{1B}[\(start.style)m\(text)\u{1B}[0m" }
      if let link = start.link { text = "\u{1B}]8;;\(link)\u{1B}\\\(text)\u{1B}]8;;\u{1B}\\" }
      result += text
      index = end
    }
    return result
  }

  private func paint(_ text: String, _ style: String, _ drawing: TableDrawing) -> String {
    let shown =
      drawing.ascii ? text.map { TableDrawing.asciiGlyphs[$0] ?? String($0) }.joined() : text
    return drawing.colour && !style.isEmpty ? "\u{1B}[\(style)m\(shown)\u{1B}[0m" : shown
  }

  /// The status column: nine columns wide, right-aligned (docs/cli/build.md § "The status column").
  private func statusText(_ drawing: TableDrawing, now: Date) -> String {
    let text: String
    let style: String
    switch status {
    case .none: return String(repeating: " ", count: Self.statusWidth)
    case .cached: (text, style) = ("cached", TableStyle.muted)
    case .time(let seconds): (text, style) = (TableText.time(seconds), "")
    case .failed: (text, style) = ("failed", TableStyle.failedStatus)
    case .cancelled: (text, style) = ("cancelled", TableStyle.cancelled)
    case .running(let since):
      let since = now.timeIntervalSince(since)
      let elapsed = since.isFinite ? min(max(since, 0), 366 * 24 * 3600) : 0
      let frames = drawing.ascii ? Self.asciiSpinner : Self.spinner
      let frame = frames[Int(elapsed * 10) % frames.count]
      (text, style) = ("\(frame) \(TableText.time(elapsed))", TableStyle.running)
    }
    let padding = String(repeating: " ", count: max(Self.statusWidth - DisplayWidth.of(text), 0))
    return padding + (drawing.colour && !style.isEmpty ? "\u{1B}[\(style)m\(text)\u{1B}[0m" : text)
  }
}
