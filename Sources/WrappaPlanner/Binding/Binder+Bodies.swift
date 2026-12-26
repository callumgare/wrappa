import WrappaSyntax

// The bodies of a statement: a block's, an `IF`'s branches, a `WITH`.
// - docs/wrapp/blocks-and-scope.md § "Body contexts"
extension Binder {
  /// A node's body and branches, in the frame its keyword opens.
  mutating func bindBody(
    of node: Node, _ body: [Node], rule: BodyRule, point: String?, frame: Frame, depth: Int,
    into bound: inout BoundStatement
  ) {
    guard depth < Self.deepest else {
      report(
        "too-deep", "Blocks nest more than \(Self.deepest) deep here: wrappa reads no deeper.",
        at: node.location)
      bound.body = []
      return
    }
    var child = frame.child(rule, point: point)
    if case .with = rule {
      child.withOf = node.keyword.uppercased()
      // docs/wrapp/blocks-and-scope.md § "Body contexts" - a custom instruction's body that's
      // a launch's has a launch's WITHs.
      if frame.point == "INSTRUCTION", bodyModes.last??.mode == .launch {
        child.context = .launchWith
      }
    }
    if case .with = rule, frame.point == "INSTRUCTION", let mode = bodyModes.last, mode == nil {
      bound.body = []
      bindUndecidedWith(node, child, depth: depth, into: &bound)
      return
    }
    var first = child
    bound.body = bindBody(body, in: &first, depth: depth + 1)
    // docs/wrapp/instructions/signal.md § "SIGNAL" - the block holds one ON, naming its watcher.
    if child.context == .signal && !first.watcherSeen {
      report(
        "missing-watcher", "A SIGNAL block names its watcher with one ON line.",
        at: node.location)
    }
    bound.branches = node.branches.map { branch in
      var next = child
      return bindBody(branch.body, in: &next, depth: depth + 1)
    }
  }

  /// The `WITH` of a custom instruction no line so far has made a build's or a launch's: a
  /// build's, unless it holds what only a launch's takes, which makes the instruction a
  /// launch's (docs/wrapp/blocks-and-scope.md § "Body contexts").
  private mutating func bindUndecidedWith(
    _ node: Node, _ child: Frame, depth: Int, into bound: inout BoundStatement
  ) {
    // A use's WITH is its body; a command's, a branch after it.
    let isUse = node.withKeyword != nil
    func bodies(_ binder: inout Binder, _ frame: Frame) -> [[BoundStatement]] {
      (isUse ? [node.body ?? []] : node.branches.map(\.body)).map { body in
        var next = frame
        return binder.bindBody(body, in: &next, depth: depth + 1)
      }
    }
    func set(_ bodies: [[BoundStatement]]) {
      if isUse { bound.body = bodies.first } else { bound.branches = bodies }
    }
    var build = self
    set(bodies(&build, child))
    guard build.problems.count > problems.count else {
      self = build
      return
    }
    var launch = self
    launch.bodyModes[launch.bodyModes.count - 1] = (.launch, node.location.line)
    var inLaunch = child
    inLaunch.context = .launchWith
    let branches = bodies(&launch, inLaunch)
    guard launch.problems.count < build.problems.count else {
      self = build
      return
    }
    set(branches)
    self = launch
  }

  /// A `WITH` at the end of a line is a code instruction's use's: what its process and its
  /// work do is heard there. One written as a block is its statements, each with its own.
  ///
  /// docs/wrapp/syntax.md § "`WITH`: what's attached to a statement"
  mutating func checkTakesWith(_ node: Node, _ meaning: BoundStatement.Meaning) {
    guard let place = node.withKeyword else { return }
    let name = node.keyword.uppercased()
    switch meaning {
    case .keyword:
      report(
        "unexpected-with", "\(name) takes no WITH.", at: place)
    case .custom where custom[name]?.code == nil:
      report(
        "unexpected-with",
        "\(name) is written as a block, so it takes no WITH: give one to the statements in its "
          + "block that need it.", at: place)
    default: break
    }
  }
}
