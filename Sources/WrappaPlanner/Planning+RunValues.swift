import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A run's values: each span of its statement worked out where it's reached
// (docs/building/planning.md § "Values").
extension Planning {
  /// Works out the values of a run's spans where it's reached: each `${…}` as it comes to
  /// here, each path in full. `chunks` limits it to the chunks up to one (an `IF`'s up to
  /// the branch it took); the rest are `null`.
  mutating func workOutValues(of id: Int, chunks: Int?) {
    let statement = recorder.statements[recorder.runs[id - 1].statement - 1]
    var sources = recorder.pathSources[statement.id] ?? []
    let folder =
      recorder.fileOf[statement.id].map { program.files[$0].folder }
      ?? request.file.deletingLastPathComponent()
    let core = isCoreModuleFile(statement.id)
    var values: [JSONValue?] = []
    for (index, chunk) in statement.content.enumerated() {
      let scalars = Array(chunk.display.unicodeScalars)
      for span in chunk.spans {
        if span.kind == "path" {
          let source = sources.isEmpty ? nil : sources.removeFirst()
          guard index == 0, let source else {
            values.append(nil)
            continue
          }
          values.append(
            chunks.map { index <= $0 } ?? true
              ? pathValue(source, folder: folder, asWritten: core) : nil)
          continue
        }
        guard chunks.map({ index <= $0 }) ?? true, span.start + 2 < span.end,
          span.end <= scalars.count
        else {
          values.append(nil)
          continue
        }
        var inner = String.UnicodeScalarView()
        inner.append(contentsOf: scalars[(span.start + 2)..<(span.end - 1)])
        values.append(quietValue(of: String(inner), at: chunk.at ?? statementPlace))
      }
    }
    recorder.values[id] = values
  }

  /// Where a value with no place of its own is said to be.
  var statementPlace: SourceLocation {
    SourceLocation(file: fileName, line: 1, column: 1)
  }

  /// A `${…}`'s value as the build reads it here, or nil where it isn't known when planned
  /// or can't be worked out; what's wrong with it is the statement's planning's to report.
  mutating func quietValue(of text: String, at location: SourceLocation) -> JSONValue? {
    let expression = Expression(text: text, location: location)
    guard let (parsed, _) = try? ExpressionParser.parse(expression) else { return nil }
    let evaluated = quietly { try? Evaluator(scope).evaluate(parsed) }
    guard case .value(let value)? = evaluated else { return nil }
    return value
  }

  /// What reading values here does to the scope undone: what the statement's planning
  /// reads is its to note and report (docs/building/planning.md § "Values").
  func quietly<T>(_ read: () -> T) -> T {
    let saved = (
      scope.inputs, scope.inputsRead, scope.inputsReached, scope.readsUngiven, scope.storesRead,
      scope.stateReads
    )
    defer {
      (
        scope.inputs, scope.inputsRead, scope.inputsReached, scope.readsUngiven,
        scope.storesRead, scope.stateReads
      ) = saved
    }
    return read()
  }

  /// Whether a statement is a core module's file's, which is in no folder of the Mac's.
  func isCoreModuleFile(_ statement: Int) -> Bool {
    guard let file = recorder.fileOf[statement] else { return false }
    let folder = HostPath.normalized(program.files[file].folder)
    return program.cores.keys.contains {
      HostPath.normalized(CoreModuleText.folder(of: $0)) == folder
    }
  }

  /// A path's value in full, as every path in a plan is: one of the Mac's absolute, one in
  /// the app normalized, one with a scheme as written. A core module's file's relative
  /// paths are in no folder of the Mac's, so they're as written
  /// (docs/building/planning.md § "Values").
  mutating func pathValue(_ source: PathSource, folder: URL, asWritten: Bool = false)
    -> JSONValue?
  {
    let value: JSONValue?
    switch source.value {
    case .literal(let literal)?: value = literal
    case .word(let word)?:
      if case .value(let worked)? = quietly({ try? quietWord(word) }) {
        value = worked
      } else {
        value = nil
      }
    case .expression?, nil: value = nil
    }
    guard let value, let text = value.stringValue else { return value }
    if asWritten && !text.hasPrefix("/") && (source.isUse || source.meaning == .hostRelativePath) {
      return value
    }
    if source.isUse { return .string(HostPath.full(text, folder: folder)) }
    return GivenPaths.fullForm(value, meaning: source.meaning, folder: folder) { _ in }
  }

  /// A word's value worked out here, quietly.
  func quietWord(_ word: Word) throws -> Evaluated {
    if word.pieces.count == 1, case .value(let expression) = word.pieces[0] {
      return try Evaluator(scope).evaluate(ExpressionParser.parse(expression).0)
    }
    var parts: [TextPart] = []
    for piece in word.pieces {
      switch piece {
      case .text(let text): parts.append(.text(text))
      case .value(let expression): parts.append(.value(try ExpressionParser.parse(expression).0))
      }
    }
    return try Evaluator(scope).text(parts)
  }
}
