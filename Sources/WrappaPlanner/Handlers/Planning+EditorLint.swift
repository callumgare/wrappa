import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// An editor as lint sees it: registered above an `EDIT` in its file, or in a module the
/// file imports above it.
struct LintEditor {
  var by: String
  var options: [String]
  /// Its default target, as lint knows it: a path in the app, or unknown.
  var defaultTarget: JSONValue?
  var implementation: HandlerImplementation?
}

// `wrappa lint` asks each `EDIT` of a registered editor's options its editor's
// `describe`, in the `lint` phase, in stages it can't plan and branches a plan wouldn't
// take; an option no editor above it takes, options of two editors and a missing target
// are found first (docs/extensions/extension-points.md § "REGISTER EDITOR",
// docs/extensions/protocol/actions.md § "The `lint` phase").
extension Planning {
  /// Checks and asks about each well-formed `EDIT` of an editor's options, in every file.
  mutating func lintEditors() async {
    for index in program.files.indices {
      var editors: [LintEditor] = []
      await lintEditors(
        program.files[index].bound.nodes, file: index, LintPlace(), editors: &editors, depth: 0)
    }
  }

  private mutating func lintEditors(
    _ nodes: [BoundStatement], file: Int, _ place: LintPlace, editors: inout [LintEditor],
    depth: Int
  ) async {
    guard depth <= Binder.deepest else { return }
    for node in nodes {
      var inner = place
      guard case .keyword(let keyword) = node.meaning else { continue }
      switch keyword.name {
      case "REGISTER EDITOR":
        editors.append(lintEditor(node.syntax, file: file))
        continue
      case "USE":
        if let module = program.files[file].imports[node.syntax.location] {
          editors += moduleEditors(module, depth: depth + 1)
        }
        continue
      case "EDIT":
        // With no editor registered, what EDIT's options are is left to planning.
        if node.isWellFormed && !editors.isEmpty {
          await lintEdit(node, file: file, place, editors: editors)
        }
        continue
      case "STAGE":
        if let name = node.syntax.firstPlainWord?.literal {
          inner.stage =
            graph.stages[StageKey(file: file, name: name.lowercased())]?.display ?? name
        }
      case "LAUNCH":
        inner.inLaunch = true
        inner.stage = nil
      case _ where keyword.words[0] == "REGISTER":
        continue
      default:
        break
      }
      for body in [node.body ?? []] + node.branches {
        var scoped = editors
        await lintEditors(body, file: file, inner, editors: &scoped, depth: depth + 1)
      }
    }
  }

  /// The editors a module registers at its top level, and those of the modules it imports
  /// above them, in order.
  private mutating func moduleEditors(_ file: Int, depth: Int) -> [LintEditor] {
    guard depth <= Binder.deepest else { return [] }
    var editors: [LintEditor] = []
    for node in program.files[file].bound.nodes {
      guard case .keyword(let keyword) = node.meaning else { continue }
      if keyword.name == "REGISTER EDITOR" {
        editors.append(lintEditor(node.syntax, file: file))
      } else if keyword.name == "USE",
        let module = program.files[file].imports[node.syntax.location]
      {
        editors += moduleEditors(module, depth: depth + 1)
      }
    }
    return editors
  }

  /// A registration as lint uses it: its program nil when it can't be read, which
  /// planning reports.
  private func lintEditor(_ syntax: Node, file: Int) -> LintEditor {
    let options = Registration.written(syntax)
    var editor = LintEditor(
      by: registrationName(file: file, line: syntax.location.line),
      options: options["option"] ?? [])
    for case .option(let option) in syntax.items where option.name == "default-target" {
      let known = Self.lintOption(option, nodes: program.files[file].tree.nodes)
      if let text = known.stringValue, let normal = try? AppPath.normalize(text) {
        editor.defaultTarget = .string(normal)
      } else {
        editor.defaultTarget = known
      }
    }
    let words = syntax.items.compactMap { if case .word(let word) = $0 { word } else { nil } }
    if let path = words.last?.literal {
      editor.implementation = try? HandlerImplementation.read(
        path: path, checksum: options["checksum"]?.first, folder: program.files[file].folder,
        access: request.access, arch: request.mac.arch, searchPath: request.searchPath,
        copies: request.handlerCopies, core: request.coreHandlers)
    }
    return editor
  }

  /// One `EDIT` checked, and its editor asked: its error fails lint, its warnings are
  /// shown, and `unchecked: true` lists the use.
  private mutating func lintEdit(
    _ node: BoundStatement, file: Int, _ place: LintPlace, editors: [LintEditor]
  ) async {
    var failed = false
    guard
      let index = chosenEditor(node, editors: editors.map { ($0.by, $0.options) }, failed: &failed)
    else { return }
    let editor = editors[index]
    let at = node.syntax.location
    var target: JSONValue
    if let written = node.arguments.first {
      target = Self.lintValue(written.value)
      if let text = target.stringValue, !text.contains("://") {
        guard let normal = try? AppPath.normalize(text) else { return }
        target = .string(normal)
      }
    } else if let defaultTarget = editor.defaultTarget {
      target = defaultTarget
    } else {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "EDIT needs its target: the editor \(editor.by) has no default target",
          location: at))
      return
    }
    guard let implementation = editor.implementation else { return }
    var options: [JSONValue] = []
    for option in node.options where !option.declared {
      var json: [String: JSONValue] = ["name": .string(option.name)]
      if let value = option.value {
        let known = Self.lintValue(value)
        json["value"] =
          known["unknown"] != nil || known.stringValue != nil
          ? known : .string(known.jsonText)
      }
      options.append(.object(json))
    }
    let create = node.options.contains { $0.declared && $0.name == "create" }
    let useName = "EDIT (edited by \(editor.by))"
    guard
      let answer = await ask(
        implementation, provider: .editor, action: "describe", phase: .lint, name: nil,
        properties: [
          "target": target, "options": .array(options), "create": .bool(create),
          "context": [
            "used-in": place.inLaunch ? "launch" : "build",
            "stage": place.stage.map(JSONValue.string) ?? .null,
            "folder": .string(Self.folderText(program.files[file].folder)),
          ],
        ], useName: useName, at: at)
    else { return }
    for warning in answer["warnings"]?.arrayValue ?? [] {
      warnings.append(
        Problem(
          check: "handler-warning",
          message: "\(useName): \(warning.stringValue ?? warning.jsonText)", location: at))
    }
    if answer["unchecked"] == true {
      unchecked.append(
        UncheckedUse(
          keyword: node.syntax.keyword,
          reason: "its editor can't check it without planning", location: at))
    }
  }

  /// An option of a registration as lint knows it: written out, or reading only constants
  /// its file declares at its top level with values written out (a module's
  /// `--default-target=${const.prefix}`); anything else unknown, as written.
  static func lintOption(_ option: OptionItem, nodes: [Node]) -> JSONValue {
    let consts = LintConsts(nodes)
    let unknown: JSONValue = ["unknown": .string(Self.sourceText(option))]
    switch option.value {
    case nil:
      return true
    case .expression(let expression):
      return consts.value(of: expression) ?? unknown
    case .word(let word):
      var text = ""
      for piece in word.pieces {
        switch piece {
        case .text(let written): text += written
        case .value(let expression):
          guard let value = consts.value(of: expression) else { return unknown }
          text += value.stringValue ?? value.jsonText
        }
      }
      return .string(text)
    }
  }

  private static func sourceText(_ option: OptionItem) -> String {
    switch option.value {
    case nil: return ""
    case .expression(let expression): return expression.text
    case .word(let word):
      return word.pieces.map { piece in
        switch piece {
        case .text(let text): text
        case .value(let expression): "${\(expression.text)}"
        }
      }.joined()
    }
  }
}

/// Lint's constants: those a file declares at its top level whose values read nothing
/// but other such constants; every other name unknown.
final class LintConsts: ValueEnvironment {
  private let nodes: [Node]
  private var reading: Set<String> = []
  /// Those to take as unknown all the same.
  var unknown: Set<String> = []

  init(_ nodes: [Node]) { self.nodes = nodes }

  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    guard lookup.modules.isEmpty, lookup.namespace == "const", !reading.contains(lookup.name),
      !unknown.contains(lookup.name),
      let node = nodes.first(where: {
        $0.keyword.uppercased() == "CONST" && Planning.name(of: $0) == lookup.name
      }), let assignment = node.assignment
    else { return .unknown }
    reading.insert(lookup.name)
    defer { reading.remove(lookup.name) }
    return value(of: assignment).map(Evaluated.value) ?? .unknown
  }

  /// An expression's value, or nil when it reads what isn't known.
  func value(of expression: WrappaSyntax.Expression) -> JSONValue? {
    let parsed = DeepStack.run {
      Result { () throws(Problem) in try ExpressionParser.parse(expression).0 }
    }
    guard case .success(let tree) = parsed,
      case .value(let known)? = try? Evaluator(self).evaluate(tree)
    else { return nil }
    return known
  }
}
