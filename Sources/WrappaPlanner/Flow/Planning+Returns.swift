import WrappaExtensionKit
import WrappaSyntax

// What a custom instruction's body returns, and its kind, as it's planned.
// - docs/wrapp/instructions/return.md § "RETURN" - what the instruction returns is worked out
//   from its `RETURN`, the instruction it uses worked out first, as nothing recurses
extension Planning {
  /// The names a body's `RETURN`s give what they return, with its kind where it's known:
  /// a handle's own name, or ``returnKey`` for a node made, or a use's, whose kind is what
  /// its instruction returns (worked out first, as nothing recurses).
  func returns(in body: [BoundStatement], names: NameTable) -> [(String, Schema.HandleKind?)] {
    var known: [DeclID: Schema.HandleKind?] = [:]
    return returns(in: body, names: names, known: &known, depth: 0, uses: 0)
  }

  /// How many uses deep a chain is followed on the stack it's on before it moves to a deep
  /// one, as a chain of uses is followed as deep as binding reads; a shallow one, as most
  /// are, never pays for a thread.
  private static let usesPerStack = 8

  /// The same, each instruction's kind worked out once: `known` holds what's found by its
  /// definition, and nil while it's being worked out, so a cycle can't be told rather than
  /// recursing.
  private func returns(
    in body: [BoundStatement], names: NameTable, known: inout [DeclID: Schema.HandleKind?],
    depth: Int, uses: Int
  ) -> [(String, Schema.HandleKind?)] {
    var found: [(String, Schema.HandleKind?)] = []
    func walk(_ nodes: [BoundStatement], depth: Int) {
      guard depth <= Binder.deepest, let last = nodes.last else { return }
      guard case .keyword(let keyword) = last.meaning else { return }
      if keyword.name == "IF" {
        for branch in [last.body ?? []] + last.branches { walk(branch, depth: depth + 1) }
        return
      }
      guard keyword.name == "RETURN" else { return }
      var kind = Binder.returnedKind(last, in: body) {
        returnedKind(ofUse: $0, names: names, known: &known, depth: depth, uses: uses)?.rawValue
      }.flatMap(Schema.HandleKind.init(rawValue:))
      if let stated = Binder.statedKind(last.syntax) { kind = Schema.HandleKind(rawValue: stated) }
      if last.returned != nil || last.returnedUse != nil {
        found.append((Self.returnKey, kind))
      } else if let name = last.syntax.firstPlainWord?.literal {
        found.append((name, kind))
      }
    }
    walk(body, depth: depth)
    return found
  }

  /// The kind of handle a use of an instruction returns, found by its name where the body
  /// using it is defined: a block's from its `RETURN`, a code instruction's from its
  /// signature, worked out first, as nothing recurses; nil when it can't be told.
  private func returnedKind(
    ofUse name: String, names: NameTable, known: inout [DeclID: Schema.HandleKind?], depth: Int,
    uses: Int
  ) -> Schema.HandleKind? {
    guard let id = names[NameKey.instruction(name)]?.id else { return nil }
    if let found = known[id] { return found }
    guard depth < Binder.deepest, let definition = flow.definitions[id] else { return nil }
    if let code = definition.code { return code.signature?.returns?.handleKind }
    known[id] = .some(nil)
    let body = definition.node.body ?? []
    let found: Schema.HandleKind?
    if (uses + 1) % Self.usesPerStack == 0 {
      let planning = self
      let before = known
      let (deep, after) = DeepStack.run {
        var known = before
        let found = planning.returns(
          in: body, names: definition.names, known: &known, depth: depth + 1, uses: uses + 1)
        return (found.compactMap(\.1).first, known)
      }
      found = deep
      known = after
    } else {
      found =
        returns(in: body, names: definition.names, known: &known, depth: depth + 1, uses: uses + 1)
        .compactMap(\.1).first
    }
    known[id] = .some(found)
    return found
  }
}
