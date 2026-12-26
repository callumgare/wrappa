import Foundation
import WrappaExtensionKit
import WrappaSyntax

// Every statement the run order reaches is reported where it reaches it, and listed in the
// plan where it was written; one worked out while planning travels as a point, as a
// trigger does:
// - docs/formats/events.md § "The builder's events"
// - docs/formats/plan.md § "Its schema"
extension Planning {
  /// Notes a statement worked out while planning where the run order reaches it; its place
  /// among the points pending, to fill in what it came to once it's planned. Nil in a
  /// launch, which reports nothing.
  @discardableResult
  mutating func noteStatement(_ node: BoundStatement) -> Int? {
    guard !flow.inLaunch else { return nil }
    signals.pending.append(
      .statement(
        .planned(
          keyword: node.syntax.keyword.uppercased(), written: writtenLine(node),
          at: node.syntax.location, via: expansion.via,
          run: recordsRuns ? recorder.reachedRun : nil)))
    return signals.pending.count - 1
  }

  /// What a noted declaration or `SET` came to, when it isn't its expression as written;
  /// an `INPUT`'s value, which nothing written says.
  mutating func noteResult(at index: Int?, _ value: Evaluated?, written: WrappaSyntax.Expression?) {
    guard let index, case .value(let known)? = value, signals.pending.indices.contains(index),
      case .statement(var statement) = signals.pending[index]
    else { return }
    if let written {
      let text = written.text.trimmingCharacters(in: .whitespaces)
      if text == known.jsonText || known.stringValue == text { return }
    }
    statement.result = known
    signals.pending[index] = .statement(statement)
  }

  /// Notes the `PARAM`s a body opens with where they're given their values, each with
  /// its value as its `result`; one of a handle's kind, the name it was given, from
  /// `handles` (docs/wrapp/instructions/param.md § "PARAM" - reported where it's given its value).
  mutating func noteParams(of body: [BoundStatement], handles: [String: String] = [:]) {
    for param in body.prefix(while: { $0.syntax.keyword.uppercased() == "PARAM" }) {
      let noted = noteStatement(param)
      guard let name = ParamLine(param.syntax).name else { continue }
      let value = handles[name].map { Evaluated.value(.string($0)) } ?? scope.params[name]
      noteResult(at: noted, value, written: nil)
      // docs/formats/plan.md § "The run order" - a PARAM runs where it's given its
      // value, with that value as its result.
      let run: Int?
      if case .value(let known)? = value {
        run = recordRun(at: param.syntax.location, result: known)
      } else {
        run = recordRun(at: param.syntax.location, result: nil)
      }
      // The builder reaches its run where it's noted.
      // docs/formats/events.md § "Runs reached and ended"
      if let noted, case .statement(var statement) = signals.pending[noted] {
        statement.run = run
        signals.pending[noted] = .statement(statement)
      }
    }
  }

  /// The names a use gives its definition's `PARAM`s of a handle's kind, as written.
  static func givenHandleNames(_ use: BoundStatement, _ definition: Definition) -> [String: String]
  {
    let kinds = handleParams(of: definition)
    var names: [String: String] = [:]
    let given =
      use.arguments.map { ($0.slot.name, $0.value) }
      + use.options.filter(\.declared).map { ($0.name, $0.value) }
    for (name, value) in given where kinds[name] != nil {
      if case .literal(.string(let text))? = value { names[name] = text }
    }
    return names
  }

  /// The statements pending, taken out of the points, which keep the rest: for a node
  /// listed among the steps (a `MOUNT`, a `TRIGGER`, a `LAYER-HINT`), whose `before` they
  /// go in, so they're listed and reported before it.
  mutating func takePendingStatements() -> [PlannedPoint] {
    let taken = signals.pending.filter { $0.statement != nil }
    signals.pending.removeAll { $0.statement != nil }
    return taken
  }

  /// A declaration's or `SET`'s value once planned.
  func declaredValue(_ keyword: String, _ node: Node) -> Evaluated? {
    guard let name = Self.name(of: node) else { return nil }
    switch keyword {
    case "INPUT": return scope.declaration([], "input", name).flatMap { scope.inputs[$0]?.value }
    case "CONST": return scope.declaration([], "const", name).flatMap { scope.consts[$0] }
    case "STATE", "SET":
      return scope.declaration([], "state", name).flatMap { scope.states[$0]?.value }
    default: return nil
    }
  }

  /// A statement's line as written, continuation lines joined; a block's first line. The
  /// line its handler gave, for a code instruction's statement; its keyword alone where its
  /// file's text isn't to hand.
  func writtenLine(_ node: BoundStatement) -> String {
    node.written ?? writtenLine(node.syntax)
  }

  /// A node's line as written, from its file's text, as far as its `THEN` when it has one;
  /// for a command written as a block, with its first line.
  func writtenLine(_ syntax: Node) -> String {
    guard let file = program.files.first(where: { $0.name == syntax.location.file }) else {
      return syntax.keyword.uppercased()
    }
    let lines = file.tree.lines
    var parts: [String] = []
    var index = syntax.location.line - 1
    while lines.indices.contains(index), index < syntax.lineRange.upperBound {
      // One after a `THEN` starts partway along its line.
      let skipped = index == syntax.location.line - 1 ? syntax.location.column - 1 : 0
      let then = syntax.thenKeyword.flatMap { $0.line - 1 == index ? $0.column + 3 : nil }
      var line = String(
        scalars: lines[index].unicodeScalars.prefix(then ?? .max).dropFirst(skipped)
      )
      .trimmingCharacters(in: .whitespacesAndNewlines)
      guard line.hasSuffix("\\") else {
        parts.append(line)
        break
      }
      line.removeLast()
      parts.append(line.trimmingCharacters(in: .whitespaces))
      index += 1
    }
    // docs/wrapp/syntax.md § "A command as a block" - known by its first line.
    if let block = syntax.raw?.block, lines.indices.contains(block.rows.lowerBound - 1) {
      parts.append(lines[block.rows.lowerBound - 1].trimmingCharacters(in: .whitespaces))
      if block.rows.count > 1 { parts.append("…") }
    }
    let text = parts.filter { !$0.isEmpty }.joined(separator: " ")
    return text.isEmpty ? syntax.keyword.uppercased() : text
  }
}
