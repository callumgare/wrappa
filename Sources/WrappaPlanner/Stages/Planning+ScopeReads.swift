import WrappaExtensionKit
import WrappaSyntax

// The scope check's declarations and reads.
// - docs/wrapp/blocks-and-scope.md § "Finding a name"
// - docs/cli/lint.md § "What it checks"
extension Planning {
  /// Declares a name: one what's there already has, for another declaration, is
  /// declared twice (docs/wrapp/blocks-and-scope.md § "Finding a name").
  mutating func declare(
    _ key: String, file: Int, at location: SourceLocation, names: inout NameTable, what: String
  ) {
    let id = DeclID(file, location)
    if let existing = names[key], existing.id != id {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "\(what) is declared already, on line \(existing.id.line)"
            + (existing.id.file == file ? "" : " of \(program.files[existing.id.file].name)")
            + ": nothing is declared twice in what a stage has, its own, inherited through "
            + "FROM, or the top level's", location: location))
      return
    }
    names[key] = NameEntry(id: id)
  }

  /// Checks every value a node reads names something declared above it.
  mutating func checkReads(_ node: Node, file: Int, names: NameTable, params: Set<String>) {
    var expressions: [Expression] = []
    for item in node.items {
      switch item {
      case .word(let word):
        for case .value(let expression) in word.pieces { expressions.append(expression) }
      case .option(let option):
        switch option.value {
        case .word(let word)?:
          for case .value(let expression) in word.pieces { expressions.append(expression) }
        case .expression(let expression)?: expressions.append(expression)
        case nil: break
        }
      }
    }
    expressions += [node.assignment, node.expression].compactMap { $0 }
    for case .value(let expression, _) in node.raw?.parts ?? [] { expressions.append(expression) }
    for expression in expressions { checkReads(expression, names: names, params: params) }
  }

  /// Checks the names an expression reads: inputs, consts and states, a module's through
  /// its name, `FOR`s' items and params. Other namespaces are read where they're planned.
  mutating func checkReads(_ expression: Expression, names: NameTable, params: Set<String>) {
    guard let parsed = parsed(expression) else { return }
    for (lookup, location) in parsed.located {
      switch lookup.namespace {
      case "input", "const", "state", "loop":
        let key = NameKey.value(lookup.modules, lookup.namespace, lookup.name)
        if names[key] == nil, !Self.throughUnread(lookup.modules, in: names) {
          problems.append(undeclared(lookup, file: file(of: location), at: location))
        } else if checked.fromOnly.contains(key) {
          problems.append(readOnlyThroughFrom(key, at: location))
        }
      case "param" where lookup.modules.isEmpty:
        if !params.contains(lookup.name) {
          problems.append(
            Problem(
              check: "undeclared-name",
              message: "\(lookup.base) isn't a PARAM of the block it's read in, or of its file",
              location: location))
        }
      case "handler" where lookup.modules.isEmpty:
        // docs/extensions/extension-points.md § "REGISTER" - only in an `UNPACKER`'s,
        // `PATH-SCHEME`'s or `COMMAND-RUNNER`'s block, each its own fields.
        guard let fields = checked.handlerFields else {
          problems.append(
            Problem(
              check: "undeclared-name",
              message: "\(lookup.base) is read only in the block of a REGISTER UNPACKER, "
                + "PATH-SCHEME or COMMAND-RUNNER, which gives it", location: location))
          continue
        }
        if !fields.contains(lookup.name) {
          problems.append(
            Problem(
              check: "undeclared-name",
              message: "\(lookup.base) isn't given here: this block's handler is given "
                + fields.sorted().map { "${handler.\($0)}" }.joined(separator: ", "),
              location: location))
        }
      default:
        continue
      }
    }
  }

  /// A name only the top level's `FROM` gives, read by a statement that takes effect with a
  /// target, where `FROM` is skipped (docs/wrapp/instructions/from.md § "FROM").
  func readOnlyThroughFrom(_ key: String, at location: SourceLocation) -> Problem {
    Self.readOnlyThroughFrom(key, at: location)
  }

  static func readOnlyThroughFrom(_ key: String, at location: SourceLocation) -> Problem {
    Problem(
      check: "read-only-through-from",
      message: "\(Self.shown(key)) is only the FROM stage's, and this takes effect with a "
        + "--target too, which skips FROM: declare it at the top level, above FROM, or use "
        + "it in a step", location: location)
  }

  /// The file a location is in.
  func file(of location: SourceLocation) -> Int {
    program.files.firstIndex { $0.name == location.file } ?? 0
  }

  /// A name read that isn't declared above it: one declared below says so.
  func undeclared(_ lookup: Lookup, file: Int, at location: SourceLocation) -> Problem {
    let key = NameKey.value(lookup.modules, lookup.namespace, lookup.name)
    if let line = checked.declaredLines[file]?[key], line >= location.line {
      return Problem(
        check: "undeclared-name",
        message: "\(lookup.base) is read here, but declared below, on line \(line), or where "
          + "this stage doesn't see it: a value is read only below its declaration, in the run "
          + "order", location: location)
    }
    return Problem(
      check: "undeclared-name", message: "\(lookup.base) isn't declared here", location: location)
  }

  /// The line each `INPUT`, `CONST` and `STATE` of a file is first declared on.
  static func declarationLines(_ nodes: [Node], depth: Int = 0) -> [String: Int] {
    guard depth <= Binder.deepest else { return [:] }
    var lines: [String: Int] = [:]
    for node in nodes {
      let keyword = node.keyword.uppercased()
      if ["INPUT", "CONST", "STATE"].contains(keyword), let name = node.firstPlainWord?.literal {
        let key = NameKey.value([], keyword.lowercased(), name)
        lines[key] = min(lines[key] ?? Int.max, node.location.line)
      }
      for body in [node.body ?? []] + node.branches.map(\.body) {
        lines.merge(declarationLines(body, depth: depth + 1)) { min($0, $1) }
      }
    }
    return lines
  }
}

/// A custom instruction registered with a block, as the scope check found it: its body, its
/// file, and the names and params where it's defined.
struct ScopeDefinition {
  var node: BoundStatement
  var file: Int
  var names: NameTable
  var params: Set<String>
}
