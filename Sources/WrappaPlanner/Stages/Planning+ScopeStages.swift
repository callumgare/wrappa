import WrappaExtensionKit
import WrappaSyntax

// The scope check's stages: where each runs in the top level, what each has at its end,
// and the stage a name written in a `FROM` or a `stage://` path names
// (docs/wrapp/blocks-and-scope.md § "Inherited scope").
extension Planning {
  /// The built `.wap` file's stages its top level needs, each with the first top-level node
  /// that needs it, through `ADD stage://` and what the stages it adds from need in turn
  /// (docs/execution-model.md § "Without one" - a stage it needs runs at the step that
  /// needs it).
  mutating func findCuts() {
    var pending: [(StageKey, Int)] = []
    for (index, node) in program.files[0].bound.nodes.enumerated() {
      for (name, _) in StageGraph.stageSources(in: [node.syntax]) where !name.contains("::") {
        pending.append((StageKey(file: 0, name: name.lowercased()), index))
      }
      // docs/wrapp/instructions/from.md § "FROM" - the stage runs where FROM is reached.
      if case .keyword(let keyword) = node.meaning, keyword.name == "FROM",
        let name = node.syntax.firstPlainWord?.literal, !name.contains("/"), !name.contains("::")
      {
        pending.append((StageKey(file: 0, name: name.lowercased()), index))
      }
    }
    while let (key, index) = pending.popLast() {
      guard graph.stages[key] != nil, (checked.cuts[key] ?? Int.max) > index else { continue }
      checked.cuts[key] = index
      pending += graph.ownNeeds(of: key).map { ($0.0, index) }
    }
  }

  /// What a stage has at its end, checking its body (once): what it's built `FROM`, the
  /// top level as it stands where it runs, and its own declarations
  /// (docs/wrapp/blocks-and-scope.md § "Inherited scope").
  mutating func stageEndNames(_ key: StageKey) -> NameTable {
    if let known = checked.stageEnds[key] { return known }
    guard let info = graph.stages[key], !checked.visiting.contains(key) else { return [:] }
    checked.visiting.insert(key)
    defer { checked.visiting.remove(key) }
    let timeline = topLevelNames(of: key.file)
    // Without a target, a stage the top level needs sees it as it stands at the node that
    // needs it, and lint says so whether or not a target is given; a module's top level
    // has no tree, so its stages see all of it.
    let top = key.file == 0 ? timeline[checked.cuts[key] ?? timeline.count - 1] : timeline.last!
    var names = top
    if let from = info.from, let written = from.literal, !written.contains("/") {
      if let (target, prefix) = resolveStage(written, file: key.file, names: top) {
        let inherited = NameKey.prefixed(stageEndNames(target), prefix)
        merge(inherited, into: &names, at: info.node.syntax.location)
      } else if !Self.throughUnread(written.components(separatedBy: "::").dropLast(), in: top) {
        problems.append(undeclaredStage(written, at: from.location))
      }
    }
    checkBody(
      info.node.body ?? [], file: key.file, names: &names, params: fileParams(key.file),
      topLevel: false)
    checked.stageEnds[key] = names
    return names
  }

  /// Names merged in, as a stage built `FROM` another starts with the top level's and its
  /// parent's: one name for two declarations is declared twice.
  mutating func merge(_ other: NameTable, into names: inout NameTable, at location: SourceLocation)
  {
    for (key, entry) in other.sorted(by: { $0.key < $1.key }) {
      if let existing = names[key], existing.id != entry.id {
        problems.append(
          Problem(
            check: "declared-twice",
            message: "\(key) is declared twice in what this stage has: in the stage it's built "
              + "FROM, and above where it runs", location: location))
        continue
      }
      names[key] = entry
    }
  }

  /// The stage a name written in a `FROM` or a `stage://` path names, with what its
  /// names are written in front of here: one of the file's own, found anywhere in it; a
  /// module's, through its module's name (`engine::base`), once its `USE` is above; or
  /// one a module imported `DIRECTLY` brings.
  func resolveStage(_ written: String, file: Int, names: NameTable) -> (StageKey, String)? {
    let parts = written.components(separatedBy: "::")
    if parts.count == 1, graph.stages[StageKey(file: file, name: written.lowercased())] != nil {
      return (StageKey(file: file, name: written.lowercased()), "")
    }
    guard let stage = names[NameKey.stage(written)]?.stage else { return nil }
    let prefix = parts.dropLast().map { $0.lowercased() + "::" }.joined()
    return (stage, stage.file == file ? "" : prefix)
  }

  func undeclaredStage(_ written: String, at location: SourceLocation) -> Problem {
    Problem(
      check: "undeclared-name",
      message: "no stage \(written) is declared here: "
        + (written.contains("::")
          ? "a module's stage is named through a USE above it"
          : "a stage is a STAGE of this file, or of a module imported DIRECTLY"),
      location: location)
  }
}
