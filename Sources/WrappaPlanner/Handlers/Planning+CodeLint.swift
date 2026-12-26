import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// `wrappa lint` asks every use of a code instruction whether it's right, in stages it
// can't plan and `IF` branches a plan wouldn't take, once wrappa's own check of it against
// the signature has passed (docs/extensions/executable-handlers.md § "When it's linted",
// docs/extensions/protocol/actions.md § "The `lint` phase").
extension Planning {
  /// Whether any file registers a code instruction.
  private var hasCodeInstructions: Bool { !program.code.registrations.isEmpty }

  /// Where a use is, as lint tells its handler.
  struct LintPlace {
    var stage: String?
    var inLaunch = false
  }

  /// Asks each well-formed use of a code instruction, in every file, `describe` in the
  /// `lint` phase.
  mutating func lintCodeUses() async {
    guard hasCodeInstructions else { return }
    for index in program.files.indices {
      await lintCodeUses(program.files[index].bound.nodes, file: index, LintPlace(), depth: 0)
    }
  }

  private mutating func lintCodeUses(
    _ nodes: [BoundStatement], file: Int, _ place: LintPlace, depth: Int
  ) async {
    guard depth <= Binder.deepest else { return }
    for node in nodes {
      var inner = place
      switch node.meaning {
      case .custom(let name):
        if node.isWellFormed, let instruction = program.files[file].instructions[name],
          case .signed(let implementation, let signature)? = instruction.code
        {
          await lintCodeUse(
            node, file: file, place, implementation: implementation, signature: signature)
        }
      case .keyword(let keyword):
        // docs/extensions/protocol/actions.md § "The actions" - context.stage is the
        // stage by its name as a plan sends it, a module's through its namespace, and null
        // in a launch.
        if keyword.name == "STAGE", let name = node.syntax.firstPlainWord?.literal {
          inner.stage =
            graph.stages[StageKey(file: file, name: name.lowercased())]?.display ?? name
        }
        if keyword.name == "LAUNCH" {
          inner.inLaunch = true
          inner.stage = nil
        }
      default:
        break
      }
      for body in [node.body ?? []] + node.branches {
        await lintCodeUses(body, file: file, inner, depth: depth + 1)
      }
    }
  }

  /// One use asked: its values known without planning given, the rest marked unknown; its
  /// `context` only where it is. Its answer's `error` fails lint, its `warnings` are
  /// shown, and `unchecked: true` lists it.
  private mutating func lintCodeUse(
    _ node: BoundStatement, file: Int, _ place: LintPlace, implementation: HandlerImplementation,
    signature: CodeSignature
  ) async {
    let at = node.syntax.location
    let useName = node.syntax.keyword.uppercased()
    let wrappas = Set(CodeSignature.wrappasOptions.map(\.name))
    var options: [JSONValue] = []
    var process = needsProcess(node, events: signature.events)
    for option in node.options where option.declared {
      if wrappas.contains(option.name) {
        if option.name == "monitor-process" { process = true }
        continue
      }
      var json: [String: JSONValue] = ["name": .string(option.name)]
      if let value = option.value { json["value"] = Self.lintValue(value) }
      options.append(.object(json))
    }
    let arguments = node.arguments.map { Self.lintValue($0.value) }
    let folder = program.files[file].folder
    var properties: [String: JSONValue] = [
      "instruction": .string(useName), "options": .array(options),
      "arguments": .array(arguments),
      "context": [
        "used-in": place.inLaunch ? "launch" : "build",
        "stage": place.stage.map(JSONValue.string) ?? .null,
        "folder": .string(Self.folderText(folder)),
      ],
    ]
    if process { properties["process"] = ["started-by": "instruction"] }
    let name = useName.components(separatedBy: "::").last ?? useName
    guard
      let answer = await ask(
        implementation, action: "describe", phase: .lint, name: name,
        properties: properties, useName: useName, at: at)
    else { return }
    for warning in answer["warnings"]?.arrayValue ?? [] {
      warnings.append(
        Problem(
          check: "handler-warning",
          message: "\(useName): \(warning.stringValue ?? warning.jsonText)",
          location: at))
    }
    if answer["unchecked"] == true {
      unchecked.append(
        UncheckedUse(
          keyword: node.syntax.keyword,
          reason: "its handler can't check it without planning", location: at))
    }
  }

  /// A value as lint sends it: one written out (a word, or an expression reading no
  /// name, such as `["comic-sans"]`), anything else `{"unknown": "<its source text>"}`.
  static func lintValue(_ value: BoundValue) -> JSONValue {
    switch value {
    case .literal(let known):
      return known
    case .expression(let expression):
      let parsed = DeepStack.run {
        Result { () throws(Problem) in try ExpressionParser.parse(expression).0 }
      }
      if case .success(let tree) = parsed,
        case .value(let known)? = try? Evaluator(NothingKnown()).evaluate(tree)
      {
        return known
      }
    case .word:
      break
    }
    return ["unknown": .string(sourceText(value))]
  }
}

/// Lint's names: none is known without planning.
final class NothingKnown: ValueEnvironment {
  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    .unknown
  }
}

extension Planning {
  /// The problems a use's steps found, each at the use, naming it: a step's place is the
  /// use's line, through the instruction (docs/extensions/protocol/actions.md § "Statements").
  mutating func placeProblems(from start: Int, at location: SourceLocation, useName: String) {
    for index in problems.indices.dropFirst(start) {
      guard let found = problems[index].location, found.file == location.file,
        found.line == location.line
      else { continue }
      problems[index].location = location
      if !problems[index].message.contains(useName) {
        problems[index].message = "\(useName)'s step: " + problems[index].message
      }
    }
  }
}
