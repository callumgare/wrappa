import WrappaExtensionKit
import WrappaSyntax

/// A declaration, by where it's written: what a name with inherited scope stands for. Two
/// names for one declaration (a module's `CONST` reached through the top level and through
/// `FROM`) are one, never declared twice.
struct DeclID: Hashable {
  var file: Int
  var line: Int
  var column: Int
  /// For a declaration a custom instruction's body makes, which of its uses made it: each
  /// use declares its own (docs/wrappfile/blocks-and-scope.md § "In a `REGISTER` block").
  var expansion = 0

  init(_ file: Int, _ location: SourceLocation, expansion: Int = 0) {
    self.file = file
    line = location.line
    column = location.column
    self.expansion = expansion
  }
}

/// A stage: the file it's written in, and its name in lower case, as a stage's name is
/// found in any case (docs/wrappfile/syntax.md § "Names' rules").
struct StageKey: Hashable {
  var file: Int
  var name: String
}

/// What a name stands for in what a stage has: a declaration, and for a module's stage
/// (`engine::stage.base`), the stage.
struct NameEntry: Hashable {
  var id: DeclID
  var stage: StageKey?
}

/// The names a stage, or the top level, has at a point in the run order, by key:
/// `const.dir`, `engine::state.mode`, `instruction.PATCH`, `tools::instruction.INSTALL`,
/// `module.engine`, `engine::stage.base`. A module's are under its name, `::` and their
/// own key.
/// See docs/wrappfile/blocks-and-scope.md § "Finding a name".
typealias NameTable = [String: NameEntry]

/// The keys names are found by.
enum NameKey {
  /// A value's: `const.dir`, or a module's through its name, `engine::const.dir`. A
  /// module's name is found in any case.
  static func value(_ modules: [String], _ namespace: String, _ name: String) -> String {
    modules.map { $0.lowercased() + "::" }.joined() + namespace + "." + name
  }

  /// An instruction's, as written (`PATCH`, `TOOLS::INSTALL`), found in any case.
  static func instruction(_ written: String) -> String {
    let parts = written.components(separatedBy: "::")
    return parts.dropLast().map { $0.lowercased() + "::" }.joined() + "instruction."
      + parts.last!.uppercased()
  }

  /// A stage's, through its modules' names (`engine::base`), found in any case.
  static func stage(_ written: String) -> String {
    let parts = written.components(separatedBy: "::")
    return parts.dropLast().map { $0.lowercased() + "::" }.joined() + "stage."
      + parts.last!.lowercased()
  }

  /// An imported module's own name.
  static func module(_ name: String) -> String { "module." + name.lowercased() }

  /// The name of a module that couldn't be read, so nothing named through it is reported
  /// again.
  static func unread(_ name: String) -> String { "unread." + name.lowercased() }

  /// Whether a name is global, never under a module's name: a path scheme's
  /// (`scheme.wine`), an editor's option's (`editor.registry`), and the registrations an
  /// unpacker or scheme is found by.
  static func isGlobal(_ key: String) -> Bool {
    key.hasPrefix("scheme.") || key.hasPrefix("handler.") || key.hasPrefix("editor.")
  }

  /// What a module brings, under its name: each key with `<name>::` in front.
  static func prefixed(_ names: NameTable, _ prefix: String) -> NameTable {
    guard !prefix.isEmpty else { return names }
    return Dictionary(uniqueKeysWithValues: names.map { (prefix + $0.key, $0.value) })
  }
}

/// A stage as written: its `STAGE` node, its name, and what it's built `FROM`.
struct StageInfo {
  var key: StageKey
  /// Its name as its `STAGE` writes it.
  var name: String
  var node: BoundNode
  /// The word after `FROM`, if it has one.
  var from: Word?
  /// Its name as the built Wrappfile calls it: a module's through the module's name
  /// (docs/building/planning.md § "Its schema").
  var display: String
  /// Every name the built Wrappfile can call it by, through each chain of imports.
  var names: [String] = []
}

/// Every stage of every file read, by key, in the order written.
struct StageGraph {
  var stages: [StageKey: StageInfo] = [:]
  var order: [StageKey] = []

  init() {}

  /// Collects the stages: a name declared twice in a file is an error, and one written
  /// all in upper case a warning (docs/wrappfile/syntax.md § "Names' rules").
  init(_ program: Program, problems: inout [Problem], warnings: inout [Problem]) {
    for (index, file) in program.files.enumerated() {
      for node in file.bound.nodes {
        guard case .keyword(let keyword) = node.meaning, keyword.name == "STAGE",
          let word = node.syntax.firstPlainWord, let name = word.literal
        else { continue }
        let key = StageKey(file: index, name: name.lowercased())
        if let first = stages[key] {
          problems.append(
            Problem(
              check: "declared-twice",
              message: "a stage \(name) is declared already, on line "
                + "\(first.node.syntax.location.line): stage names are found in any case",
              location: word.location))
          continue
        }
        if name.contains(where: \.isLetter) && name == name.uppercased() {
          warnings.append(
            Problem(
              check: "uppercase-name",
              message: "the stage \(name) is written in upper case, as an instruction is: "
                + "write it \(name.lowercased()) to keep the two apart", location: word.location))
        }
        let words = node.syntax.items.compactMap { item -> Word? in
          if case .word(let word) = item { word } else { nil }
        }
        let from = words.count == 3 && words[1].literal?.uppercased() == "FROM" ? words[2] : nil
        stages[key] = StageInfo(
          key: key, name: name, node: node, from: from, display: file.prefix + name,
          names: file.prefixes.map { $0 + name })
        order.append(key)
      }
    }
  }

  /// The stage the target names, as the built Wrappfile calls it, in any case.
  func target(_ name: String) -> StageKey? {
    order.first { key in
      stages[key]!.names.contains { $0.lowercased() == name.lowercased() }
    }
  }

  /// The stages of one file another names directly, written out: its `FROM` and its
  /// `ADD stage://` sources, in its body and branches; those of other files aside.
  func ownNeeds(of key: StageKey) -> [(StageKey, SourceLocation)] {
    guard let info = stages[key] else { return [] }
    var found: [(StageKey, SourceLocation)] = []
    if let from = info.from, let name = from.literal, !name.contains("/"), !name.contains("::") {
      let target = StageKey(file: key.file, name: name.lowercased())
      if stages[target] != nil { found.append((target, from.location)) }
    }
    for (name, location) in Self.stageSources(in: info.node.syntax.body ?? [])
    where !name.contains("::") {
      let target = StageKey(file: key.file, name: name.lowercased())
      if stages[target] != nil { found.append((target, location)) }
    }
    return found
  }

  /// The stages `ADD stage://<stage>/…` sources name in nodes, at any depth, as written.
  /// A name a stage `PARAM` declares is the stage given, not the file's, in its body and
  /// the blocks inside it (docs/wrappfile/instructions.md § "PARAM" - a stage given hides
  /// a stage of the same name).
  static func stageSources(
    in nodes: [Node], depth: Int = 0, hidden: Set<String> = []
  ) -> [(String, SourceLocation)] {
    guard depth <= Binder.deepest else { return [] }
    var found: [(String, SourceLocation)] = []
    for node in nodes {
      if node.keyword.uppercased() == "ADD", let source = addSource(node),
        let (stage, _) = StagePath.split(source.text), !hidden.contains(stage.lowercased())
      {
        found.append((stage, source.location))
      }
      let body = node.body ?? []
      found += stageSources(in: body, depth: depth + 1, hidden: hidden.union(stageParams(body)))
      for branch in node.branches {
        found += stageSources(in: branch.body, depth: depth + 1, hidden: hidden)
      }
    }
    return found
  }

  /// The names a body's stage `PARAM`s declare, in lower case, as a stage's name is found
  /// in any case.
  static func stageParams(_ body: [Node]) -> Set<String> {
    Set(
      body.prefix { $0.keyword.uppercased() == "PARAM" }.compactMap { node -> String? in
        let param = ParamLine(node)
        guard let kind = param.options["kind"].flatMap({ $0 }), kind.lowercased() == "stage"
        else { return nil }
        return param.name?.lowercased()
      })
  }

  /// An `ADD`'s source, written out: its first word.
  static func addSource(_ node: Node) -> (text: String, location: SourceLocation)? {
    guard let word = node.firstPlainWord, let text = word.literal else { return nil }
    return (text, word.location)
  }

  /// The stages of each file that build on or add from themselves, directly or through
  /// others: one cycle each, by its stages, the first written first
  /// (docs/wrappfile/blocks-and-scope.md § "Inherited scope").
  func cycles() -> [[StageKey]] {
    // Tarjan's strongly connected components.
    var index = 0
    var indices: [StageKey: Int] = [:]
    var lowest: [StageKey: Int] = [:]
    var stack: [StageKey] = []
    var onStack: Set<StageKey> = []
    var found: [[StageKey]] = []
    func visit(_ key: StageKey) {
      indices[key] = index
      lowest[key] = index
      index += 1
      stack.append(key)
      onStack.insert(key)
      for (next, _) in ownNeeds(of: key) {
        if indices[next] == nil {
          visit(next)
          lowest[key] = min(lowest[key]!, lowest[next]!)
        } else if onStack.contains(next) {
          lowest[key] = min(lowest[key]!, indices[next]!)
        }
      }
      guard lowest[key] == indices[key] else { return }
      var component: [StageKey] = []
      while let top = stack.popLast() {
        onStack.remove(top)
        component.append(top)
        if top == key { break }
      }
      let selfNeeding = component.count == 1 && ownNeeds(of: key).contains { $0.0 == key }
      if component.count > 1 || selfNeeding {
        found.append(component.sorted { line(of: $0) < line(of: $1) })
      }
    }
    for key in order where indices[key] == nil { visit(key) }
    return found.sorted { (line(of: $0[0]), $0[0].file) < (line(of: $1[0]), $1[0].file) }
  }

  private func line(of key: StageKey) -> Int { stages[key]?.node.syntax.location.line ?? 0 }
}

/// `stage://<stage>/<path>`: a path in another stage's tree, the stage's name ending at
/// the first `/` (docs/wrappfile/paths.md § "`stage://`").
package enum StagePath {
  /// The stage's name and the path after it, or nil for a path that isn't one.
  package static func split(_ path: String) -> (stage: String, path: String)? {
    guard path.lowercased().hasPrefix("stage://") else { return nil }
    let rest = path.dropFirst("stage://".count)
    guard let slash = rest.firstIndex(of: "/") else { return (String(rest), "") }
    return (String(rest[..<slash]), String(rest[rest.index(after: slash)...]))
  }
}
