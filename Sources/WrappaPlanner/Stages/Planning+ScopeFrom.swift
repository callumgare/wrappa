import WrappaExtensionKit
import WrappaSyntax

// The scope check's part for the top level's `FROM`: where it's written, what it passes on
// to the top level alone, and what a statement that takes effect with a target may not
// read through it (docs/wrapp/instructions/from.md § "FROM").
extension Planning {
  /// A top-level `FROM`: once, above the first step; the names its stage has at its end
  /// passed on to the top level, a module's aside, which never runs it
  /// (docs/wrapp/instructions/from.md § "FROM").
  mutating func checkTopLevelFrom(
    _ node: BoundStatement, file: Int, names: inout NameTable, from: inout TopLevelFrom
  ) {
    let location = node.syntax.location
    defer { from.reached = true }
    checkReads(node.syntax, file: file, names: names, params: fileParams(file))
    if from.reached {
      problems.append(
        Problem(
          check: "from-twice",
          message: "the top level has a FROM already: it's one stage, so it builds on one base; "
            + "add what's wanted from another stage with ADD stage://", location: location))
      return
    }
    if let step = from.stepAt {
      problems.append(
        Problem(
          check: "from-below-step",
          message: "FROM is below the top level's first step, on line \(step.line): write it "
            + "above every step, as the stage's tree would replace their work",
          location: location))
      return
    }
    let isModule = program.files[file].isModule
    if isModule {
      warnings.append(
        Problem(
          check: "module-top-level-step",
          message: "FROM at a module's top level never runs: a module's top level runs "
            + "without a tree when it's imported", location: location))
    }
    guard let word = node.syntax.firstPlainWord, let written = word.literal,
      !written.contains("/")
    else { return }
    guard let (target, prefix) = resolveStage(written, file: file, names: names) else {
      if !Self.throughUnread(written.components(separatedBy: "::").dropLast(), in: names) {
        problems.append(undeclaredStage(written, at: word.location))
      }
      return
    }
    // A module's FROM never runs, so it passes nothing on.
    if isModule { return }
    for (key, entry) in NameKey.prefixed(stageEndNames(target), prefix) where names[key] == nil {
      names[key] = entry
      from.passedOn.insert(key)
    }
  }

  /// Whether a top-level node is a step a `FROM` must be above: what `wrappa fmt` counts as
  /// one, and `ON BUILD END`, whose body holds steps (docs/wrapp/instructions/from.md § "FROM").
  static func isTopLevelStep(_ node: Node) -> Bool {
    let words = node.keyword.split(separator: " ").map { $0.uppercased() }
    switch words.first {
    case _ where treeKeywords.contains(words.first ?? ""): return true
    case "IF", "FOR", "LAYER-HINT":
      return (node.body ?? []).contains(where: isTopLevelStep)
        || node.branches.contains { $0.body.contains(where: isTopLevelStep) }
    case "ON": return words == ["ON", "BUILD", "END"]
    default: return KeywordTable.keyword(startingWith: words) == nil
    }
  }

  /// Whether a node reads as a step: what runs a process or changes the tree, or a use of
  /// a custom, module or code instruction. A block's own line doesn't, its body's steps do.
  static func readsAsStep(_ node: BoundStatement) -> Bool {
    switch node.meaning {
    case .custom, .unchecked: true
    case .keyword(let keyword): treeKeywords.contains(keyword.name)
    case .unknown: false
    }
  }

  /// Each top-level `LAUNCH` block's reads of names only the top level's `FROM` gives,
  /// wherever the block is written: it starts from the build's end
  /// (docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block").
  mutating func checkLaunchesThroughFrom(file: Int, names: NameTable, passedOn: Set<String>) {
    guard !passedOn.isEmpty else { return }
    for node in program.files[file].bound.nodes where node.syntax.body != nil {
      guard case .keyword(let keyword) = node.meaning, keyword.name == "LAUNCH" else { continue }
      checked.fromOnly = passedOn
      checkLaunchReadsThroughFrom(node, file: file, names: names)
      checked.fromOnly = []
    }
  }

  /// A top-level `LAUNCH` block's reads of names only the top level's `FROM` gives, each
  /// `read-only-through-from`; what else it reads is checked when the target is planned.
  mutating func checkLaunchReadsThroughFrom(
    _ node: BoundStatement, file: Int, names: NameTable
  ) {
    let (before, warned) = (problems.count, warnings.count)
    var inner = names
    let inEnd = checked.inEndBody
    checked.inEndBody = true
    checkBody(node.body ?? [], file: file, names: &inner, params: fileParams(file), topLevel: false)
    checked.inEndBody = inEnd
    let found = problems[before...].filter { $0.check == "read-only-through-from" }
    problems.removeSubrange(before...)
    problems += found
    warnings.removeSubrange(warned...)
  }
}

/// What the scope check has found of a file's top-level `FROM` so far.
struct TopLevelFrom {
  var reached = false
  /// Where the first top-level step is, which a `FROM` must be above.
  var stepAt: SourceLocation?
  /// The names only it gave the top level.
  var passedOn: Set<String> = []
}
