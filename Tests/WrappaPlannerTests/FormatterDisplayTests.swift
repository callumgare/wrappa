import Foundation
import Testing
import WrappaSyntax
import WrappaTestSupport

@testable import WrappaPlanner

/// A node's chunks, as lines of the formatted file.
private struct ChunkRows {
  /// Where its keyword is.
  var location: WrappaSyntax.SourceLocation
  /// Each chunk's rows, from 0.
  var rows: [[Int]]
  /// Whether the last chunk is its `END`.
  var hasEnd: Bool
  /// The comment ending each chunk.
  var comments: [String?]
  /// The rows of its command, when it's written as a block.
  var command: [Int]
  /// For an `ON … THEN <statement>`, the column of the statement on its line, a display of
  /// its own.
  var then: Int?
}

/// The chunks of every node of a file, in the order written.
private func chunkRows(of tree: SyntaxTree) -> [ChunkRows] {
  var result: [ChunkRows] = []
  func walk(_ nodes: [Node]) {
    for node in nodes {
      var rows = [Array(node.lineRange).map { $0 - 1 }]
      var comments = [node.comment]
      for branch in node.branches {
        rows.append(Array(branch.lineRange).map { $0 - 1 })
        comments.append(branch.comment)
      }
      if let end = node.endLocation, node.endLine != nil {
        rows.append([end.line - 1])
        comments.append(node.endLine?.comment)
      }
      let command = node.raw?.block.map { $0.rows.map { $0 - 1 } } ?? []
      let inner = node.body?.first?.location
      let isThen = inner?.line == node.lineRange.last
      result.append(
        ChunkRows(
          location: node.location, rows: rows, hasEnd: node.endLine != nil, comments: comments,
          command: command,
          then: isThen ? inner?.column : nil))
      walk(node.body ?? [])
      for branch in node.branches { walk(branch.body) }
    }
  }
  walk(tree.nodes)
  return result
}

/// What a chunk's display must be: its lines in the formatted file, comment lines and the
/// comment ending it removed, the statement's indent taken off each line.
private func expectedDisplay(
  rows: [Int], comment: String?, indent: Int, lines: [String]
) -> String {
  var kept = rows.map { lines[$0] }.filter {
    !$0.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix("#")
  }
  if let comment, var last = kept.popLast() {
    if last.hasSuffix(comment) { last.removeLast(comment.count) }
    while last.last == " " || last.last == "\t" { last.removeLast() }
    kept.append(last)
  }
  return kept.map { line in
    var dropped = 0
    var rest = Substring(line)
    while dropped < indent, rest.first == " " {
      rest = rest.dropFirst()
      dropped += 1
    }
    return String(rest)
  }.joined(separator: "\n")
}

extension String {
  fileprivate func trimmingSuffix(while drops: (Character) -> Bool) -> String {
    var kept = Substring(self)
    while let last = kept.last, drops(last) { kept.removeLast() }
    return String(kept)
  }
}

/// The `.wap` files whose statements every display is checked against: the examples
/// gallery's and the fmt fixtures' (both what they're given and what fmt writes).
private func wapFiles() throws -> [URL] {
  let manager = FileManager.default
  var files: [URL] = []
  let examples = Repo.root.appending(path: "examples", directoryHint: .isDirectory)
  for name in try manager.contentsOfDirectory(atPath: examples.path(percentEncoded: false)) {
    let file = examples.appending(path: "\(name)/app.wap")
    if manager.fileExists(atPath: file.path(percentEncoded: false)) { files.append(file) }
  }
  let fmt = Repo.fixtures.appending(path: "fmt", directoryHint: .isDirectory)
  for name in try manager.contentsOfDirectory(atPath: fmt.path(percentEncoded: false)) {
    for file in ["input.wap", "expected.wap"] {
      let url = fmt.appending(path: "\(name)/\(file)")
      if manager.fileExists(atPath: url.path(percentEncoded: false)) { files.append(url) }
    }
  }
  return files.sorted { $0.path < $1.path }
}

/// The text a span covers in a display, by Unicode scalars.
private func covered(_ span: DisplaySpan, in display: String) -> String {
  let scalars = Array(display.unicodeScalars)
  var text = String.UnicodeScalarView()
  text.append(contentsOf: scalars[span.start..<span.end])
  return String(text)
}

private func span(_ start: Int, _ end: Int, _ kind: DisplaySpan.Kind) -> DisplaySpan {
  DisplaySpan(start: start, end: end, kind: kind)
}

/// docs/formats/plan.md § "Content and spans" - display is fmt's layout of the chunk,
/// comments removed: its first line at no indent, continuation lines as fmt indents them.
@Suite struct FormatterDisplayTests {
  @Test(arguments: try wapFiles())
  func everyChunkIsFmtsLayoutWithCommentsRemoved(file: URL) throws {
    let text = try String(contentsOf: file, encoding: .utf8)
    let name = file.lastPathComponent
    guard let formatted = try? Formatter.format(text, file: name).text else { return }
    let tree = Parser.parse(formatted, file: name, signatures: Signatures())
    let lines = tree.lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    let displays = try Formatter.displays(of: formatted, file: name)
    for node in chunkRows(of: tree) {
      let (location, rows) = (node.location, node.rows)
      let chunks = try #require(displays[location], "no display for the node at \(location)")
      #expect(chunks.count == rows.count, "\(location): one display a chunk")
      for (index, chunk) in chunks.enumerated() where index < rows.count {
        let indent = location.column - 1
        var lines = lines
        // What's before a THEN's statement, and the statement, each without the other.
        let first = location.line - 1
        lines[first] = String(repeating: " ", count: indent) + lines[first].dropFirst(indent)
        if let then = node.then, let last = rows[index].last {
          lines[last] = String(lines[last].prefix(then - 1)).trimmingSuffix(while: { $0 == " " })
        }
        // An END is indented as its body is, whatever the indent its statement's line keeps
        // (one whose signature isn't known).
        let isEnd = node.hasEnd && index == rows.count - 1
        let closing = rows[index].first.map { lines[$0].prefix { $0 == " " }.count } ?? 0
        let header = expectedDisplay(
          rows: rows[index], comment: node.then == nil ? node.comments[index] : nil,
          indent: isEnd ? closing : indent, lines: lines)
        // A command's own lines are the shell's, its comments with them.
        let below = index == 0 ? node.command.map { String(lines[$0].dropFirst(indent)) } : []
        #expect(
          chunk.text == ([header] + below).joined(separator: "\n"),
          "\(location), chunk \(index)")
      }
    }
    // A file not yet formatted displays the same chunks: display doesn't depend on how
    // the statement was laid out.
    let asWritten = try Formatter.displays(of: text, file: name)
    #expect(
      asWritten.values.flatMap { $0.map(\.text) }.sorted()
        == displays.values.flatMap { $0.map(\.text) }.sorted(), "\(file.path)")
  }

  /// docs/formats/plan.md § "Content and spans" - spans are in order of start, a
  /// span before one inside it; an expression span is a `${…}`; offsets in Unicode
  /// scalars, end exclusive.
  @Test(arguments: try wapFiles())
  func spansLandOnTheirText(file: URL) throws {
    let text = try String(contentsOf: file, encoding: .utf8)
    guard let displays = try? Formatter.displays(of: text, file: file.lastPathComponent)
    else { return }
    for (location, chunks) in displays {
      for chunk in chunks {
        let length = chunk.text.unicodeScalars.count
        var previous: DisplaySpan?
        for span in chunk.spans {
          #expect(0 <= span.start && span.start < span.end && span.end <= length, "\(location)")
          guard span.end <= length, span.start < span.end else { continue }
          let covered = covered(span, in: chunk.text)
          switch span.kind {
          case .expression:
            #expect(covered.hasPrefix("${") && covered.hasSuffix("}"), "\(location): \(covered)")
          case .path:
            #expect(!covered.hasPrefix(" ") && !covered.hasSuffix(" "), "\(location): \(covered)")
          }
          if let previous {
            #expect(
              previous.start < span.start
                || (previous.start == span.start && previous.end >= span.end),
              "\(location): spans out of order")
          }
          previous = span
        }
      }
    }
  }

  /// The parts of the example's `app.wap` its statements' displays are checked against.
  static let specsExample = """
    INPUT edition --default=cd   # "cd" or "floppy"
    STAGE scummvm
      CONST scummvm-version = "2026.4.0"
      ADD --checksum=${const.scummvm-checksum} \\
          --unpack=ScummVM.app \\
          https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \\
          Resources/ScummVM.app
    END
    STAGE game FROM scummvm
      IF ${input.edition} == "floppy"
        ADD icon-floppy.icns Resources/icon.icns
      ELSE IF ${input.edition} == "cd"
        ADD icon.icns Resources/icon.icns
      ELSE
        ADD icon-other.icns Resources/icon.icns
      END
      FOR patch IN ${input.patches}
        ADD patches/${const.patch}.diff Resources/patches/
        RUN patch -d Resources/bass-cd-1.2 -p1 \\
            -i ../patches/${const.patch}.diff
      END
    END

    """

  /// docs/formats/plan.md § "An example" - the plan's statements and their spans, as
  /// the example's `app.wap` holds them.
  @Test func theSpecsExampleDisplaysAsItSays() throws {
    let text = Self.specsExample
    let displays = try Formatter.displays(of: text, file: "app.wap")
    func at(_ line: Int, _ column: Int) -> [DisplayChunk]? {
      displays[WrappaSyntax.SourceLocation(file: "app.wap", line: line, column: column)]
    }
    #expect(at(1, 1) == [DisplayChunk(text: "INPUT edition --default=cd", spans: [])])
    #expect(
      at(4, 3) == [
        DisplayChunk(
          text: """
            ADD --checksum=${const.scummvm-checksum} \\
                --unpack=ScummVM.app \\
                https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \\
                Resources/ScummVM.app
            """,
          spans: [
            span(15, 40, .expression), span(74, 184, .path), span(116, 140, .expression),
            span(149, 173, .expression), span(191, 212, .path),
          ])
      ])
    #expect(
      at(9, 1) == [
        DisplayChunk(text: "STAGE game FROM scummvm", spans: []),
        DisplayChunk(text: "END", spans: []),
      ])
    #expect(
      at(10, 3) == [
        DisplayChunk(
          text: "IF ${input.edition} == \"floppy\"", spans: [span(3, 19, .expression)]),
        DisplayChunk(
          text: "ELSE IF ${input.edition} == \"cd\"", spans: [span(8, 24, .expression)]),
        DisplayChunk(text: "ELSE", spans: []),
        DisplayChunk(text: "END", spans: []),
      ])
    #expect(
      at(13, 5) == [
        DisplayChunk(
          text: "ADD icon.icns Resources/icon.icns",
          spans: [span(4, 13, .path), span(14, 33, .path)])
      ])
    #expect(
      at(17, 3) == [
        DisplayChunk(
          text: "FOR patch IN ${input.patches}", spans: [span(13, 29, .expression)]),
        DisplayChunk(text: "END", spans: []),
      ])
    #expect(
      at(18, 5) == [
        DisplayChunk(
          text: "ADD patches/${const.patch}.diff Resources/patches/",
          spans: [span(4, 31, .path), span(12, 26, .expression), span(32, 50, .path)])
      ])
    // docs/formats/plan.md § "Content and spans" - a raw command's words aren't
    // paths; its continuation line is indented as fmt indents it.
    #expect(
      at(19, 5) == [
        DisplayChunk(
          text: "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n    -i ../patches/${const.patch}.diff",
          spans: [span(59, 73, .expression)])
      ])
  }

  /// docs/formats/plan.md § "Content and spans" - a quoted word's path span includes
  /// its quotes; a path that's one `${…}` is a path span with an expression span of the
  /// same extent.
  @Test func pathsQuotedAndWhole() throws {
    let displays = try Formatter.displays(
      of: "ADD   \"my files/${const.sub}.txt\"   Resources/\nADD ${const.whole} Resources/\n",
      file: "app.wap")
    #expect(
      displays[WrappaSyntax.SourceLocation(file: "app.wap", line: 1, column: 1)] == [
        DisplayChunk(
          text: "ADD \"my files/${const.sub}.txt\" Resources/",
          spans: [span(4, 31, .path), span(14, 26, .expression), span(32, 42, .path)])
      ])
    #expect(
      displays[WrappaSyntax.SourceLocation(file: "app.wap", line: 2, column: 1)] == [
        DisplayChunk(
          text: "ADD ${const.whole} Resources/",
          spans: [span(4, 18, .path), span(4, 18, .expression), span(19, 29, .path)])
      ])
  }

  /// docs/formats/plan.md § "Content and spans" - offsets in Unicode scalars; and
  /// docs/wrapp/syntax.md § "Places in a file" - an emoji is one, an `e` and a combining
  /// accent two.
  @Test func offsetsAreInUnicodeScalars() throws {
    let line = "RUN echo \"\u{1F3AE} cafe\u{301}\" ${const.name}"
    let displays = try Formatter.displays(of: line + "\n", file: "app.wap")
    #expect(
      displays[WrappaSyntax.SourceLocation(file: "app.wap", line: 1, column: 1)] == [
        DisplayChunk(text: line, spans: [span(19, 32, .expression)])
      ])
  }

  /// docs/formats/plan.md § "Content and spans" - a registered instruction's display
  /// is laid out by its signature: its keyword upper-cased, one space between its words,
  /// and a path span on an argument whose kind is a path.
  @Test func aCustomInstructionsDisplayUsesItsSignature() throws {
    let text = """
      REGISTER INSTRUCTION copy-in
        PARAM source --kind=host-relative-path
        PARAM into --option --default=Resources/
        ADD ${param.source} ${param.into}
      END
      copy-in   --into=Resources/x/   assets/a.txt

      """
    let displays = try Formatter.displays(of: text, file: "app.wap")
    #expect(
      displays[WrappaSyntax.SourceLocation(file: "app.wap", line: 6, column: 1)] == [
        DisplayChunk(
          text: "COPY-IN --into=Resources/x/ assets/a.txt", spans: [span(28, 40, .path)])
      ])
  }

  /// docs/formats/plan.md § "Content and spans" - display is fmt's layout, and fmt
  /// never changes what a line means (docs/cli/fmt.md § "The style"): an option no signature
  /// knows is kept as written.
  @Test func anUnknownOptionIsKeptAsWritten() throws {
    let displays = try Formatter.displays(
      of: "add --chmd=755  hello.txt  Resources/\n", file: "app.wap")
    #expect(
      displays[WrappaSyntax.SourceLocation(file: "app.wap", line: 1, column: 1)] == [
        DisplayChunk(
          text: "ADD --chmd=755 hello.txt Resources/",
          spans: [span(15, 24, .path), span(25, 35, .path)])
      ])
  }
}
