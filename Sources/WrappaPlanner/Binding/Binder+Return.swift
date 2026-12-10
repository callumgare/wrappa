import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// `RETURN` in a custom instruction's body: where it's written, and what it returns.
// docs/wrappfile/instructions.md § "RETURN"
extension Binder {
  /// Checks a `REGISTER INSTRUCTION` body's `RETURN`s: each the last node of the body, or
  /// of each branch of a final `IF`, never an early exit (`return-not-last`); a final `IF`
  /// returning in one branch returns in every one, `ELSE` included (`missing-return`); and
  /// every one returns the same kind of handle, the one its `--kind` says (`wrong-kind`).
  mutating func checkReturns(in body: [BoundNode]) {
    placeReturns(body, final: true, depth: 0)
    var kinds: [(String, SourceLocation)] = []
    collectKinds(body, all: body, into: &kinds, depth: 0)
    if let (first, _) = kinds.first, let (other, at) = kinds.first(where: { $0.0 != first }) {
      report(
        "wrong-kind",
        "every path returns one kind of handle: one returns \(first.withArticle), this "
          + "\(other.withArticle)", at: at)
    }
  }

  private mutating func placeReturns(_ nodes: [BoundNode], final: Bool, depth: Int) {
    guard depth <= Self.deepest else { return }
    for (index, node) in nodes.enumerated() {
      let last = final && index == nodes.count - 1
      if Self.isReturn(node) {
        if !last {
          report(
            "return-not-last",
            "RETURN is the last node of its instruction's body, or of each branch of a final "
              + "IF: it's never an early exit", at: node.syntax.location)
        }
        continue
      }
      if Self.isRegister(node) { continue }
      let bodies = [node.body ?? []] + node.branches
      let isIf = Self.keyword(of: node) == "IF"
      for body in bodies { placeReturns(body, final: last && isIf, depth: depth + 1) }
      guard last && isIf, bodies.contains(where: { Self.mayReturn($0) }) else { continue }
      let hasElse = node.syntax.branches.contains { $0.keyword.uppercased() == "ELSE" }
      if !hasElse || !bodies.allSatisfy({ Self.alwaysReturns($0) }) {
        report(
          "missing-return",
          "a final IF that returns a handle returns one in every branch, with an ELSE, so "
            + "every path returns one", at: node.syntax.location)
      }
    }
  }

  /// The kind each `RETURN` returns, where it can be told: from the node it returns, or
  /// the declaration in the body it names; with its own `--kind`, checked against it.
  private mutating func collectKinds(
    _ nodes: [BoundNode], all body: [BoundNode], into kinds: inout [(String, SourceLocation)],
    depth: Int
  ) {
    guard depth <= Self.deepest else { return }
    for node in nodes {
      if Self.isRegister(node) { continue }
      if Self.isReturn(node) {
        let stated = Self.statedKind(node.syntax)
        if let stated, Schema.HandleKind(rawValue: stated) == nil {
          report(
            "wrong-kind",
            "RETURN --kind=\(stated): a custom instruction returns a handle, never a value, "
              + "for now", at: node.syntax.location)
        }
        let found = Self.returnedKind(node, in: body)
        if let stated, let found, stated != found {
          report(
            "wrong-kind",
            "RETURN --kind=\(stated), but what's returned is \(found.withArticle)",
            at: node.syntax.location)
        }
        if let kind = found ?? stated { kinds.append((kind, node.syntax.location)) }
        continue
      }
      for inner in [node.body ?? []] + node.branches {
        collectKinds(inner, all: body, into: &kinds, depth: depth + 1)
      }
    }
  }

  /// `RETURN`'s own `--kind`, written before what it returns.
  static func statedKind(_ node: Node) -> String? {
    let words = node.keyword.split(separator: " ").dropFirst().prefix { $0.hasPrefix("--") }
    for word in words where word.lowercased().hasPrefix("--kind=") {
      return String(word.dropFirst("--kind=".count)).lowercased()
    }
    for case .option(let option) in node.items where option.name == "kind" {
      if case .word(let word)? = option.value { return word.literal?.lowercased() }
    }
    return nil
  }

  /// The kind of handle a `RETURN` returns: that of the node it makes, or of what its
  /// body declares under the name it gives; nil when it can't be told here.
  static func returnedKind(_ node: BoundNode, in body: [BoundNode]) -> String? {
    if let keyword = node.returned { return handleKind(made: keyword.words[0]) }
    guard node.returnedUse == nil, let name = node.syntax.firstPlainWord?.literal else {
      return nil
    }
    return declaredKind(of: name, in: body, depth: 0)
  }

  private static func declaredKind(of name: String, in nodes: [BoundNode], depth: Int) -> String? {
    guard depth <= deepest else { return nil }
    for node in nodes {
      let keyword = keyword(of: node) ?? ""
      if keyword == "PARAM", ParamLine(node.syntax).name == name {
        return ParamLine(node.syntax).options["kind"].flatMap { $0 }?.lowercased()
      }
      if ["START", "MOUNT"].contains(keyword), node.syntax.asName?.literal == name {
        return handleKind(made: keyword)
      }
      if ["SIGNAL", "STORE", "LOCK", "STATE"].contains(keyword),
        node.syntax.firstPlainWord?.literal == name
      {
        return handleKind(made: keyword)
      }
      if isRegister(node) { continue }
      for inner in [node.body ?? []] + node.branches {
        if let kind = declaredKind(of: name, in: inner, depth: depth + 1) { return kind }
      }
    }
    return nil
  }

  /// The kind of handle a keyword's node makes.
  static func handleKind(made keyword: String) -> String? {
    switch keyword.uppercased() {
    case "START": "process"
    case "MOUNT": "mount"
    case "SIGNAL": "signal"
    case "STORE": "store"
    case "LOCK": "lock"
    case "STATE": "state"
    default: nil
    }
  }

  static func keyword(of node: BoundNode) -> String? {
    if case .keyword(let keyword) = node.meaning { keyword.name } else { nil }
  }

  static func isReturn(_ node: BoundNode) -> Bool { keyword(of: node) == "RETURN" }

  static func isRegister(_ node: BoundNode) -> Bool {
    keyword(of: node)?.hasPrefix("REGISTER") ?? false
  }

  /// Whether a body returns on some path.
  private static func mayReturn(_ body: [BoundNode]) -> Bool {
    body.contains { node in
      isReturn(node)
        || (keyword(of: node) == "IF"
          && ([node.body ?? []] + node.branches).contains(where: mayReturn))
    }
  }

  /// Whether a body returns on every path: it ends with a `RETURN`, or a final `IF` that
  /// does in every branch, `ELSE` included.
  private static func alwaysReturns(_ body: [BoundNode]) -> Bool {
    guard let last = body.last else { return false }
    if isReturn(last) { return true }
    guard keyword(of: last) == "IF",
      last.syntax.branches.contains(where: { $0.keyword.uppercased() == "ELSE" })
    else { return false }
    return ([last.body ?? []] + last.branches).allSatisfy(alwaysReturns)
  }
}

extension Binder {
  /// The handles a body declares by name: its `PARAM`s, a `START`'s or `MOUNT`'s `AS`, a
  /// `SIGNAL`'s, `STORE`'s, `LOCK`'s or `STATE`'s name, in its blocks too.
  static func handleNames(in nodes: [Node], depth: Int) -> Set<String> {
    guard depth <= deepest else { return [] }
    var names: Set<String> = []
    for node in nodes {
      let keyword = node.keyword.uppercased()
      if ["START", "MOUNT"].contains(keyword), let name = node.asName?.literal {
        names.insert(name)
      }
      if ["PARAM", "SIGNAL", "STORE", "LOCK", "STATE"].contains(keyword),
        let name = node.firstPlainWord?.literal
      {
        names.insert(name)
      }
      if keyword.hasPrefix("REGISTER") { continue }
      for body in [node.body ?? []] + node.branches.map(\.body) {
        names.formUnion(handleNames(in: body, depth: depth + 1))
      }
    }
    return names
  }
}

extension Binder {
  /// A custom instruction's body holds what a stage holds, or what a launch holds: its first
  /// line that only one takes decides which, and a line only the other takes is
  /// `wrong-context` (docs/wrappfile/blocks-and-scope.md § "Contexts").
  mutating func decideBody(_ keyword: Keyword, _ node: Node) -> Bool {
    guard !bodyModes.isEmpty, let mode = mode(of: keyword) else { return true }
    guard let (decided, line) = bodyModes[bodyModes.count - 1] else {
      bodyModes[bodyModes.count - 1] = (mode, node.location.line)
      return true
    }
    guard decided != mode else { return true }
    report(
      "wrong-context",
      "a custom instruction's body is what a stage holds or what a launch holds: line \(line) "
        + "makes this one \(decided == .launch ? "a launch's" : "a build's"), and "
        + "\(keyword.name) is \(mode == .launch ? "a launch's" : "a build's") only",
      at: node.location)
    return false
  }

  /// Whether a line is a build's only or a launch's only, or nil when both take it.
  func mode(of keyword: Keyword) -> CustomInstruction.Mode? {
    if let instruction = custom[keyword.name] { return instruction.mode }
    return CustomInstruction.mode(of: keyword)
  }
}
