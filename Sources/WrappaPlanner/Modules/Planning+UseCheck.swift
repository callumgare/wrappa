import Foundation
import WrappaExtensionKit
import WrappaSyntax

// `USE` as the scope check reads it: the module's name, its params, and what it brings.
// - docs/modules/overview.md § "Its name"
// - docs/modules/overview.md § "Its params"
// - docs/modules/overview.md § "Importing directly"
extension Planning {
  mutating func checkUse(
    _ node: BoundStatement, file: Int, names: inout NameTable, params: Set<String>
  ) {
    let syntax = node.syntax
    checkReads(syntax, file: file, names: names, params: params)
    guard let module = program.files[file].imports[syntax.location] else {
      Self.markUnread(syntax, in: &names)
      return
    }
    // docs/cli/lint.md § "What it checks" - lint alone warns about a file not named `.wap`.
    // A core module is named, not a file (docs/modules/overview.md § "Core modules").
    if scope.lint, let path = syntax.firstPlainWord?.literal, path.contains("/"),
      !path.lowercased().hasSuffix(".wap")
    {
      warnings.append(
        Problem(
          check: "not-a-wap-file", message: "\(path) doesn't end in .wap",
          location: syntax.location))
    }
    let direct = Program.isDirect(syntax)
    let name = Program.moduleName(of: syntax)
    if !direct && name == nil {
      // A name AS gives that breaks the rule was reported where it's bound.
      if syntax.asName == nil {
        problems.append(
          Problem(
            check: "module-name-needed",
            message:
              "\(syntax.firstPlainWord?.literal ?? program.files[module].name) makes no module name: give "
              + "it one with AS <name>", location: syntax.location))
      }
      return
    }
    checkParams(of: module, given: syntax, file: file)
    var brought = exports(of: module)
    // docs/extensions/extension-points.md § "Its name and forms" - a scheme's name is
    // global: one the importer has already is declared twice.
    for (key, entry) in brought where NameKey.isGlobal(key) {
      if let existing = names[key], existing.id != entry.id {
        let what =
          key.hasPrefix("editor.")
          ? "the editor option --\(key.dropFirst("editor.".count))"
          : "the path scheme \(key.dropFirst("scheme.".count))://"
        problems.append(
          Problem(
            check: "declared-twice",
            message: "\(program.files[module].name) registers \(what) too, which is declared "
              + "once in what a stage has", location: syntax.location))
      } else {
        names[key] = entry
      }
    }
    brought = brought.filter { !NameKey.isGlobal($0.key) }
    if let name {
      // docs/modules/overview.md § "Its name" - two imports of a file may not share a name.
      declare(
        NameKey.module(name), file: file, at: syntax.location, names: &names,
        what: "a module named \(name)")
      if let first = checked.importedAs[file]?[module], first.name != name {
        warnings.append(
          Problem(
            check: "module-under-two-names",
            message: "\(program.files[module].name) is imported as \(first.name) on line "
              + "\(first.at.line) too: one module under two names is one instance, its top "
              + "level run once", location: syntax.location))
      }
      if checked.importedAs[file]?[module] == nil {
        checked.importedAs[file, default: [:]][module] = (name, syntax.location)
      }
      brought = NameKey.prefixed(brought, name + "::")
      for (key, entry) in brought where names[key] == nil { names[key] = entry }
      return
    }
    // docs/modules/overview.md § "Importing directly" - a name it brings that the importer
    // already has fails the build, naming both.
    let clashes = brought.keys.sorted().filter { key in
      if let existing = names[key], existing.id != brought[key]!.id { return true }
      guard key.hasPrefix("stage.") else { return false }
      let own = StageKey(file: file, name: String(key.dropFirst("stage.".count)))
      return graph.stages[own] != nil
    }
    if let clash = clashes.first {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "\(program.files[module].name), imported DIRECTLY, brings \(clash), which "
            + "this file already has", location: syntax.location))
    }
    for (key, entry) in brought where names[key] == nil { names[key] = entry }
  }

  /// A module that couldn't be read, which was reported: what's named through its name
  /// isn't reported again.
  static func markUnread(_ use: Node, in names: inout NameTable) {
    let name =
      use.asName?.literal
      ?? use.firstPlainWord?.literal.flatMap {
        Program.fileModuleName(URL(fileURLWithPath: $0).lastPathComponent)
      }
    guard let name else { return }
    names[NameKey.unread(name)] = NameEntry(id: DeclID(-1, use.location))
  }

  /// Whether a name is read through a module that couldn't be read.
  static func throughUnread(_ modules: [String], in names: NameTable) -> Bool {
    guard let first = modules.first else { return false }
    return names[NameKey.unread(first)] != nil
  }

  /// A `USE`'s params against its module's `PARAM`s: each given one declared, each with
  /// no default given; and, written out, the same as another `USE` of the module gives.
  private mutating func checkParams(of module: Int, given use: Node, file: Int) {
    let declared = program.files[module].tree.nodes.prefix { $0.keyword.uppercased() == "PARAM" }
      .map(ParamLine.init)
    var values: [String: JSONValue]? = [:]
    var given: Set<String> = []
    for case .option(let option) in use.items where option.name != "checksum" {
      given.insert(option.name)
      guard let param = declared.first(where: { $0.name == option.name }) else {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "\(program.files[module].name) has no PARAM \(option.name)"
              + (declared.isEmpty
                ? ""
                : ": it has \(declared.compactMap(\.name).joined(separator: ", "))"),
            location: option.location))
        continue
      }
      if case .word(let word)? = option.value, let text = word.literal {
        values?[option.name] = Kinds.read(text, as: Self.paramSchema(param))
      } else if option.value == nil {
        values?[option.name] = true
      } else {
        values = nil
      }
    }
    for param in declared {
      guard let name = param.name, !given.contains(name) else { continue }
      if let written = param.options["default"] {
        if let text = written {
          values?[name] = Kinds.read(text, as: Self.paramSchema(param))
        } else {
          values = nil
        }
      } else if Self.paramSchema(param).type == "boolean" {
        values?[name] = false
      } else {
        problems.append(
          Problem(
            check: "missing-option",
            message: "\(program.files[module].name) needs --\(name), a PARAM with no default",
            location: use.location))
      }
    }
    // docs/wrapp/instructions/use.md § "USE" - two USEs giving different values fail lint
    // when the values are written out.
    guard let values else { return }
    if let first = checked.writtenValues[module] {
      if first.values != values, !checked.valuesDiffer.contains(module) {
        checked.valuesDiffer.insert(module)
        problems.append(valuesDiffer(module, first.values, first.at, values, use.location))
      }
    } else {
      checked.writtenValues[module] = (values, use.location)
    }
  }

  /// A module's `PARAM`'s kind, from its `--kind` written out: text without one.
  static func paramSchema(_ param: ParamLine) -> Schema {
    guard case .some(.some(let name)) = param.options["kind"],
      case .schema(let schema) = Kinds.named(name)
    else { return .text }
    return schema
  }

  /// Two `USE`s of one module giving it different values, naming both lines and the
  /// values that differ (docs/wrapp/instructions/use.md § "USE").
  func valuesDiffer(
    _ module: Int, _ first: [String: JSONValue], _ firstAt: SourceLocation,
    _ second: [String: JSONValue], _ at: SourceLocation
  ) -> Problem {
    let differing = Set(first.keys).union(second.keys).sorted().filter { first[$0] != second[$0] }
    let described = differing.map { name in
      "--\(name)=\(first[name].map(\.description) ?? "nothing") on \(firstAt.file):"
        + "\(firstAt.line), \(second[name].map(\.description) ?? "nothing") here"
    }
    return Problem(
      check: "module-values-differ",
      message: "\(program.files[module].name) has one instance in a build, but its USEs give it "
        + "different values: " + described.joined(separator: "; "), location: at)
  }
}
