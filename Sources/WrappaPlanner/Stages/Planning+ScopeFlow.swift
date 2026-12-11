import WrappaExtensionKit
import WrappaSyntax

// What the scope check reads of custom instructions' uses and of handles.
// - docs/wrappfile/blocks-and-scope.md § "In a `REGISTER` block"
// - docs/wrappfile/blocks-and-scope.md § "Returning a handle"
extension Planning {
  /// A custom instruction's use declares in the stage using it what its body declares,
  /// a module's under the module's name, and the handle it returns under its `AS` name;
  /// the name the body gives that handle is the body's own.
  mutating func declareUse(_ name: String, _ syntax: Node, file: Int, names: inout NameTable) {
    if let id = names[NameKey.instruction(name)]?.id, let definition = checked.definitions[id] {
      let parts = name.components(separatedBy: "::").dropLast()
      let prefix = definition.file == file ? "" : parts.map { $0.lowercased() + "::" }.joined()
      var visiting: Set<DeclID> = [id]
      for key in bodyDeclarations(definition.node, definition.names, visiting: &visiting) {
        declare(
          prefix + key, file: file, at: syntax.location, names: &names,
          what: "\(Self.shown(key)), which \(name.uppercased()) declares,")
      }
    }
    if let handle = syntax.asName?.literal {
      declare(
        "handle." + handle, file: file, at: syntax.location, names: &names,
        what: "the handle \(handle)")
      // docs/wrappfile/instructions.md § "RETURN" - a returned state is the caller's,
      // under its AS name, set and read as one declared there, so one of its name declared
      // already is declared twice (clarified 2026-12-11).
      if let id = names[NameKey.instruction(name)]?.id,
        let definition = checked.definitions[id],
        returns(in: definition.node.body ?? [], names: definition.names).contains(where: {
          $0.1 == .state
        })
      {
        declare(
          NameKey.value([], "state", handle), file: file, at: syntax.location, names: &names,
          what: "state.\(handle)")
      }
    }
  }

  /// The names a custom instruction's body declares with inherited scope, its nested uses'
  /// included, but the handle it returns.
  private func bodyDeclarations(
    _ register: BoundNode, _ defined: NameTable, visiting: inout Set<DeclID>
  ) -> [String] {
    let body = register.body ?? []
    // Only the returned node's own name: another kind's of the same name is declared.
    let returned = Set(
      Self.returnedNames(body, depth: 0).flatMap { name, kind -> [String] in
        switch kind {
        case "process", "mount": ["handle." + name]
        case "state": [NameKey.value([], "state", name)]
        case nil: ["handle." + name, NameKey.value([], "state", name)]
        default: []
        }
      })
    return declarations(in: body, defined, visiting: &visiting, depth: 0).filter {
      !returned.contains($0)
    }
  }

  private func declarations(
    in nodes: [BoundNode], _ defined: NameTable, visiting: inout Set<DeclID>, depth: Int
  ) -> [String] {
    guard depth <= Binder.deepest else { return [] }
    var keys: [String] = []
    for node in nodes {
      let syntax = node.syntax
      var use = node.returnedUse.map { ($0.keyword, $0) }
      if case .custom(let name) = node.meaning { use = (name, syntax) }
      if case .keyword(let keyword) = node.meaning {
        keys += Self.ownDeclarations(keyword, syntax)
        if ["IF", "LAYER-HINT"].contains(keyword.name) {
          for body in [node.body ?? []] + node.branches {
            keys += declarations(in: body, defined, visiting: &visiting, depth: depth + 1)
          }
        }
      }
      guard let (name, written) = use else { continue }
      if let handle = written.asName?.literal { keys.append("handle." + handle) }
      guard let id = defined[NameKey.instruction(name)]?.id,
        let definition = checked.definitions[id], visiting.insert(id).inserted
      else { continue }
      let parts = name.components(separatedBy: "::").dropLast()
      let prefix =
        definition.file == file(of: syntax.location)
        ? "" : parts.map { $0.lowercased() + "::" }.joined()
      keys += bodyDeclarations(definition.node, definition.names, visiting: &visiting).map {
        prefix + $0
      }
    }
    return keys
  }

  /// What a node of a keyword declares itself: a value, an instruction, a handle.
  private static func ownDeclarations(_ keyword: Keyword, _ syntax: Node) -> [String] {
    switch keyword.name {
    case "INPUT", "CONST", "STATE":
      syntax.firstPlainWord?.literal.map { [NameKey.value([], keyword.name.lowercased(), $0)] }
        ?? []
    case "REGISTER INSTRUCTION":
      syntax.firstPlainWord?.literal.map { [NameKey.instruction($0)] } ?? []
    case "START", "MOUNT":
      syntax.asName?.literal.map { ["handle." + $0] } ?? []
    default:
      []
    }
  }

  /// The names a body's `RETURN`s give the handle they return, each with its kind where
  /// it can be told.
  static func returnedNames(_ nodes: [BoundNode], depth: Int, body: [BoundNode]? = nil)
    -> [(String, String?)]
  {
    guard depth <= Binder.deepest else { return [] }
    let body = body ?? nodes
    var names: [(String, String?)] = []
    for node in nodes {
      if case .keyword(let keyword) = node.meaning, keyword.name == "RETURN" {
        if node.returned == nil, node.returnedUse == nil,
          let name = node.syntax.firstPlainWord?.literal
        {
          names.append((name, Binder.returnedKind(node, in: body)))
        }
      } else if case .keyword(let keyword) = node.meaning, keyword.name == "IF" {
        for inner in [node.body ?? []] + node.branches {
          names += returnedNames(inner, depth: depth + 1, body: body)
        }
      }
    }
    return names
  }

  /// Handles named and made: a started process's or a mount's name, declared; the one a
  /// `STOP`, `WAIT`, `UNMOUNT` or `RETURN` names, declared above, or a `PARAM` of the
  /// block it's in (docs/wrappfile/blocks-and-scope.md § "Finding a name").
  mutating func checkHandles(
    _ keyword: Keyword, _ node: BoundNode, file: Int, names: inout NameTable, params: Set<String>
  ) {
    let syntax = node.syntax
    var read: Word?
    switch keyword.name {
    case "STOP", "WAIT", "UNMOUNT":
      read = syntax.firstPlainWord
    case "RETURN":
      if let use = node.returnedUse {
        declareUse(use.keyword, use, file: file, names: &names)
      } else if node.returned == nil {
        read = syntax.firstPlainWord
      }
    case "START", "MOUNT":
      if let name = syntax.asName?.literal, keyword.name == "START",
        let existing = names["handle." + name],
        existing.id != DeclID(file, syntax.asName!.location)
      {
        // docs/wrappfile/instructions.md § "START" - a process is started once, which the
        // plan checks too, at the same line.
        problems.append(
          Problem(
            check: "started-twice",
            message: "START … AS \(name): a process named \(name) is started already, on line "
              + "\(existing.id.line), and a process is started once", location: syntax.location))
      } else if let name = syntax.asName?.literal {
        declare(
          "handle." + name, file: file, at: syntax.asName!.location, names: &names,
          what: "the handle \(name)")
      }
    default:
      break
    }
    guard let read, let name = read.literal, names["handle." + name] == nil,
      !params.contains(name)
    else { return }
    // docs/wrappfile/instructions.md § "RETURN" - `RETURN <handle>` of any node the body
    // declares that makes one: a signal, store or lock too, which this check doesn't
    // track (clarified 2026-12-11).
    if keyword.name == "RETURN", checked.bodyHandles.last?.contains(name) == true { return }
    problems.append(
      Problem(
        check: "undeclared-name",
        message: "no handle \(name) is declared here: a process is named by START … AS, a mount by "
          + "MOUNT … AS, a custom instruction's handle by the AS its use gives it",
        location: read.location))
  }
}

extension Planning {
  /// What runs a process or changes the tree, which needs one
  /// (docs/execution-model.md § "The top level and the tree").
  static let treeKeywords: Set<String> = [
    "ADD", "RUN", "EDIT", "START", "STOP", "WAIT", "MOUNT", "UNMOUNT",
  ]

  /// A name's key as a message says it: `const.dir`, the instruction `INNER`, the handle
  /// `server`.
  static func shown(_ key: String) -> String {
    if let range = key.range(of: "instruction.") {
      return "the instruction " + key[..<range.lowerBound] + key[range.upperBound...]
    }
    if let range = key.range(of: "handle.") {
      return "the handle " + key[..<range.lowerBound] + key[range.upperBound...]
    }
    return key
  }
}
