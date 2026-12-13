import Foundation
import WrappaExtensionKit
import WrappaSyntax

// Every statement the run order reaches is reported where it reaches it, and listed in the
// plan where it was written; one worked out while planning travels as a point, as a
// trigger does:
// - docs/wrappfile/states-and-signals.md § "The builder's events"
// - docs/building/planning.md § "Its schema"
extension Planning {
  /// Notes a statement worked out while planning where the run order reaches it; its place
  /// among the points pending, to fill in what it came to once it's planned. Nil in a
  /// launch, which reports nothing.
  @discardableResult
  mutating func noteStatement(
    _ node: BoundNode, decided: String? = nil, isNode: Bool = false
  ) -> Int? {
    guard !flow.inLaunch else { return nil }
    var statement = PlannedStatement(
      keyword: node.syntax.keyword.uppercased(), written: writtenLine(node),
      at: node.syntax.location, via: expansion.via, decided: decided)
    statement.isNode = isNode
    signals.pending.append(.statement(statement))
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
  func writtenLine(_ node: BoundNode) -> String {
    node.written ?? writtenLine(node.syntax)
  }

  /// A node's line as written, from its file's text.
  func writtenLine(_ syntax: Node) -> String {
    guard let file = program.files.first(where: { $0.name == syntax.location.file }) else {
      return syntax.keyword.uppercased()
    }
    let lines = file.tree.lines
    var parts: [String] = []
    var index = syntax.location.line - 1
    while lines.indices.contains(index), index < syntax.lineRange.upperBound {
      var line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
      guard line.hasSuffix("\\") else {
        parts.append(line)
        break
      }
      line.removeLast()
      parts.append(line.trimmingCharacters(in: .whitespaces))
      index += 1
    }
    let text = parts.filter { !$0.isEmpty }.joined(separator: " ")
    return text.isEmpty ? syntax.keyword.uppercased() : text
  }
}
