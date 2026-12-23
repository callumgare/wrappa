import WrappaSyntax

// `lint` checks every `TRIGGER` against the `SIGNAL`s its file declares above it, in
// every stage and branch, built or not, as it checks the rest of the file
// (docs/cli/lint.md § "What it checks"). A plan reports the same problem where it reaches the
// `TRIGGER`, which `lint` reports once.
extension Planning {
  /// Reports `manual-trigger-only` for each `TRIGGER` in a file naming a signal the file
  /// declares above it, in the blocks it's in, with a watcher other than `MANUAL TRIGGER`
  /// (docs/wrapp/instructions/trigger.md § "TRIGGER"). A name declared twice is an error of its
  /// own (docs/wrapp/blocks-and-scope.md § "Inherited scope"), so the declarations a
  /// `TRIGGER` sees are of one signal; where `IF` branches declare it differently, it's
  /// reported only when none of them is `MANUAL TRIGGER`. A signal from elsewhere (a
  /// stage built `FROM`, where a handler is used) is left to the plan.
  mutating func lintTriggers() {
    // On a deep stack, as it walks blocks nested as deep as binding reads.
    let start = self
    self = DeepStack.run {
      var planning = start
      for file in planning.program.files {
        planning.lintTriggers(file.bound.nodes, visible: [:], depth: 0)
      }
      return planning
    }
  }

  /// Whether each signal declared is `MANUAL TRIGGER`, by name: every declaration seen.
  private typealias Visible = [String: [Bool]]

  private mutating func lintTriggers(_ nodes: [BoundStatement], visible: Visible, depth: Int) {
    guard depth <= Binder.deepest else { return }
    var visible = visible
    for node in nodes {
      guard case .keyword(let keyword) = node.meaning else { continue }
      switch keyword.name {
      case "SIGNAL":
        if node.isWellFormed, let name = node.syntax.firstPlainWord?.literal {
          visible[name, default: []].append(signalParts(node).manual)
        }
        continue
      case "TRIGGER":
        guard node.isWellFormed, let name = node.syntax.firstPlainWord?.literal,
          let declared = visible[name], !declared.contains(true)
        else { continue }
        problems.append(
          Problem(
            check: "manual-trigger-only",
            message: "TRIGGER \(name): \(name)'s watcher isn't MANUAL TRIGGER, so only its "
              + "watcher triggers it", location: node.syntax.location))
        continue
      case _ where keyword.words[0] == "REGISTER":
        // A handler's body is in the scope of where it's used, not where it's written.
        continue
      default: break
      }
      for body in [node.body ?? []] + node.branches {
        lintTriggers(body, visible: visible, depth: depth + 1)
      }
      // A plain block's declarations are its scope's (docs/wrapp/blocks-and-scope.md
      // § "In an `IF`"): what follows the block sees them.
      if keyword.name != "STAGE" { declarations(in: node, into: &visible, depth: depth + 1) }
    }
  }

  /// The `SIGNAL`s a plain block declares, at any depth of plain blocks within it.
  private mutating func declarations(
    in node: BoundStatement, into visible: inout Visible, depth: Int
  ) {
    guard depth <= Binder.deepest else { return }
    for child in ([node.body ?? []] + node.branches).joined() {
      guard case .keyword(let inner) = child.meaning, child.isWellFormed else { continue }
      if inner.name == "SIGNAL", let name = child.syntax.firstPlainWord?.literal {
        visible[name, default: []].append(signalParts(child).manual)
      } else if inner.words[0] != "REGISTER" {
        declarations(in: child, into: &visible, depth: depth + 1)
      }
    }
  }
}
