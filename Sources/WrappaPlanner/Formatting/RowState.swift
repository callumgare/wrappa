import WrappaSyntax

/// What a row of a line's output was written from: its row as written, its indent, and
/// each token's start as written, its column after the indent and its length, in Unicode
/// scalars; the comment ending it.
struct RowSource {
  var row: Int
  var pad: Int
  var tokens: [(start: Int, column: Int, length: Int)] = []
  var comment: String?
}

/// A row as it's read.
struct RowState {
  let line: [Unicode.Scalar]
  var index: Int
  var tokens: [String] = []
  /// Where the last token ended, for a comment's distance from it.
  var lastEnd: Int
  var continues = false
  /// The comment ending the row, with the blanks before it.
  var comment: String?
  var bracketOpen = false
  var done = false
  /// An option's `--name=`, before its bracketed value.
  var pending = ""
  /// Where each token starts in the row, as written.
  var starts: [Int] = []

  init(line: [Unicode.Scalar], index: Int) {
    self.line = line
    self.index = index
    lastEnd = index
  }

  /// Moves the last token, a `RUN`'s `--detach`, before the options written before it on
  /// its row (docs/cli/fmt.md § "The style").
  mutating func moveBeforeOptions() {
    guard let token = tokens.popLast(), let start = starts.popLast() else { return }
    let first = (tokens.lastIndex(of: "RUN") ?? -1) + 1
    tokens.insert(token, at: first)
    starts.insert(start, at: first)
  }

  mutating func add(_ token: String, end: Int) {
    tokens.append(token)
    starts.append(index)
    index = end
    lastEnd = end
  }

  /// The comment from `#` to the row's end, keeping its distance from what's before it.
  ///
  /// docs/cli/fmt.md § "The style" - a comment after an instruction kept the distance from
  /// it it had.
  mutating func takeComment(at hash: Int) {
    comment = String(scalars: line[min(lastEnd, hash)..<hash]) + trimmedEnd(line[hash...])
    done = true
  }
}
