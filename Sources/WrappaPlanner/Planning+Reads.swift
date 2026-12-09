import WrappaExtensionKit
import WrappaSyntax

/// What a whole Wrappfile declares and reads, every stage and branch, whatever the target:
/// for the checks that hold of the file rather than of a plan
/// (docs/cli.md § "What it checks" - in any branch).
struct FileValues {
  /// A declaration of a value: `INPUT`, `CONST` or `STATE`.
  struct Declaration {
    var namespace: String
    var name: String
    var location: SourceLocation
    /// Whether it's at the file's top level, outside every block.
    var topLevel: Bool
  }

  var declarations: [Declaration] = []
  /// Each input's first `INPUT`, by name.
  var inputs: [String: SourceLocation] = [:]
  /// Every `namespace.name` read anywhere, the file's own (not a module's).
  var reads: Set<String> = []
}

extension Planning {
  /// Reads the whole file: parses every expression in it, reporting those that don't
  /// parse and the warnings they give, and notes what it declares and reads.
  mutating func readFile(_ nodes: [Node]) {
    readNodes(nodes, topLevel: true, depth: 0)
    for declaration in file.declarations where declaration.topLevel {
      let key = "\(declaration.namespace).\(declaration.name)"
      if scope.declaredInFile[key] == nil { scope.declaredInFile[key] = declaration.location }
    }
  }

  /// It goes no deeper than binding does.
  private mutating func readNodes(_ nodes: [Node], topLevel: Bool, depth: Int) {
    guard depth <= Binder.deepest else { return }
    for node in nodes {
      let keyword = node.keyword.uppercased()
      if ["INPUT", "CONST", "STATE"].contains(keyword), let name = Self.name(of: node) {
        let namespace = keyword.lowercased()
        file.declarations.append(
          FileValues.Declaration(
            namespace: namespace, name: name, location: node.location, topLevel: topLevel))
        if keyword == "INPUT", file.inputs[name] == nil { file.inputs[name] = node.location }
      }
      // An ON STATE CHANGE follows its state, so it reads it.
      if keyword == "ON STATE CHANGE", let name = Self.name(of: node) {
        file.reads.insert("state.\(name)")
      }
      readItems(node.items)
      for expression in [node.assignment, node.expression].compactMap({ $0 }) {
        read(expression)
      }
      for case .value(let expression, _) in node.raw?.parts ?? [] { read(expression) }
      readNodes(node.body ?? [], topLevel: false, depth: depth + 1)
      for branch in node.branches {
        readItems(branch.items)
        if let expression = branch.expression { read(expression) }
        readNodes(branch.body, topLevel: false, depth: depth + 1)
      }
    }
  }

  private mutating func readItems(_ items: [Item]) {
    for item in items {
      switch item {
      case .word(let word): readWord(word)
      case .option(let option):
        switch option.value {
        case .word(let word)?: readWord(word)
        case .expression(let expression)?: read(expression)
        case nil: break
        }
      }
    }
  }

  private mutating func readWord(_ word: Word) {
    for case .value(let expression) in word.pieces { read(expression) }
  }

  private mutating func read(_ expression: Expression) {
    guard let parsed = parsed(expression) else { return }
    for lookup in parsed.lookups where lookup.modules.isEmpty {
      file.reads.insert("\(lookup.namespace).\(lookup.name)")
    }
  }
}
