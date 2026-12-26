import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What `wrappa lint` knows of a file's values without planning it: what's written out, and
/// the constants its top level declares from that. An input, a state, a param and what Mac
/// it is are unknown, and so is a constant that decides a branch, inside that branch: `IF
/// const.extra != ""` may be there because the constant is empty.
private final class WholeFileValues: ValueEnvironment {
  let consts: LintConsts
  /// The constants the branches around decide by.
  var deciding: Set<String> = []

  init(_ nodes: [Node]) { consts = LintConsts(nodes) }

  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    if lookup.modules.isEmpty, lookup.namespace == "platform" {
      guard Scope.platformValues.contains(lookup.name) else {
        throw Scope.notAPlatformValue(lookup, at: location)
      }
      return .unknown
    }
    consts.unknown = deciding
    return try consts.read(lookup, at: location)
  }
}

/// Where a statement is, for what lint checks of it without planning.
private struct WholeFilePlace {
  var file: Int
  var depth = 0
  /// Whether it's a build's step, so its files are read when it's planned; not a launch's,
  /// nor in a body that a launch may use.
  var inBuild = true
}

// What `wrappa lint` checks of every stage and branch, whether or not a plan reaches it:
// each value that's known without planning, and each file, folder and URL it names
// (docs/cli/lint.md § "What it checks").
extension Planning {
  mutating func lintWholeFile() async {
    for index in program.files.indices {
      let values = WholeFileValues(program.files[index].tree.nodes)
      await lintWhole(program.files[index].bound.nodes, WholeFilePlace(file: index), values)
    }
  }

  private mutating func lintWhole(
    _ nodes: [BoundStatement], _ place: WholeFilePlace, _ values: WholeFileValues
  ) async {
    guard place.depth <= Binder.deepest else { return }
    for node in nodes {
      lintValues(node.syntax, values)
      var inner = place
      inner.depth += 1
      if case .keyword(let keyword) = node.meaning {
        if node.isWellFormed, let instruction = keyword.instruction {
          lintKinds(node, values)
          await lintStep(instruction, node, place, values)
        }
        if keyword.name == "STAGE", place.file == 0 { lintFrom(of: node.syntax, values) }
        if keyword.name == "LAUNCH" || keyword.words[0] == "REGISTER" { inner.inBuild = false }
      }
      let around = values.deciding
      if node.syntax.keyword.uppercased() == "IF" {
        for condition in [node.syntax.expression] + node.syntax.branches.map(\.expression) {
          guard let condition, let parsed = parsed(condition) else { continue }
          values.deciding.formUnion(
            parsed.lookups.filter { $0.namespace == "const" }.map(\.name))
        }
      }
      for body in [node.body ?? []] + node.branches { await lintWhole(body, inner, values) }
      values.deciding = around
    }
  }

  /// The folder a `STAGE` is built `FROM`: a word with a `/` in it
  /// (docs/wrapp/instructions/stage.md § "STAGE").
  private mutating func lintFrom(of stage: Node, _ values: WholeFileValues) {
    guard let name = stage.firstPlainWord?.literal,
      let from = graph.stages[StageKey(file: 0, name: name.lowercased())]?.from,
      let path = wholeFileValue(from, values)?.stringValue, path.contains("/")
    else { return }
    fromPath(path, in: program.files[0].folder, at: from.location)
  }

  /// Every expression a statement has, worked out as far as it's known.
  private mutating func lintValues(_ node: Node, _ values: WholeFileValues) {
    lintValues(node.items, values)
    for expression in [node.assignment, node.expression] + node.branches.map(\.expression) {
      if let expression { _ = wholeFileValue(expression, values) }
    }
    for branch in node.branches { lintValues(branch.items, values) }
    for case .value(let expression, _) in node.raw?.parts ?? [] {
      _ = wholeFileValue(expression, values)
    }
  }

  private mutating func lintValues(_ items: [Item], _ values: WholeFileValues) {
    for item in items {
      switch item {
      case .word(let word): _ = wholeFileValue(word, values)
      case .option(let option):
        switch option.value {
        case .word(let word)?: _ = wholeFileValue(word, values)
        case .expression(let expression)?: _ = wholeFileValue(expression, values)
        case nil: break
        }
      }
    }
  }

  /// Each option and argument of a step that reads a value, checked against its slot's
  /// kind; one written out was checked by binding.
  private mutating func lintKinds(_ node: BoundStatement, _ values: WholeFileValues) {
    for option in node.options where option.declared {
      guard let value = option.value else { continue }
      _ = wholeFileValue(
        value, schema: Self.schema(of: option, in: node), slot: "--\(option.name)", values)
    }
    for argument in node.arguments {
      _ = wholeFileValue(
        argument.value, schema: Self.schema(of: argument), slot: argument.slot.name, values)
    }
  }

  private static func schema(of option: BoundOption, in node: BoundStatement) -> Schema {
    let slot = node.form?.slots.first { $0.role == .option && $0.name == option.name }
    return slot.map { $0.repeats ? ($0.schema.items ?? .any) : $0.schema } ?? .any
  }

  private static func schema(of argument: BoundArgument) -> Schema {
    argument.slot.variadic ? (argument.slot.schema.items ?? .any) : argument.slot.schema
  }

  private mutating func wholeFileValue(
    _ expression: WrappaSyntax.Expression, _ values: WholeFileValues
  ) -> JSONValue? {
    guard let parsed = parsed(expression) else { return nil }
    return wholeFileValue { () throws(Problem) in try Evaluator(values).evaluate(parsed) }
  }

  private mutating func wholeFileValue(_ word: Word, _ values: WholeFileValues) -> JSONValue? {
    if word.pieces.count == 1, case .value(let expression) = word.pieces[0] {
      return wholeFileValue(expression, values)
    }
    var parts: [TextPart] = []
    for piece in word.pieces {
      switch piece {
      case .text(let text): parts.append(.text(text))
      case .value(let expression):
        guard let parsed = parsed(expression) else { return nil }
        parts.append(.value(parsed))
      }
    }
    return wholeFileValue { () throws(Problem) in try Evaluator(values).text(parts) }
  }

  /// A value where it's known; what's wrong with it is reported.
  private mutating func wholeFileValue(_ evaluate: () throws(Problem) -> Evaluated)
    -> JSONValue?
  {
    do {
      if case .value(let known) = try evaluate() { return known }
    } catch {
      problems.append(error)
    }
    return nil
  }

  private mutating func wholeFileValue(
    _ value: BoundValue, schema: Schema, slot: String, _ values: WholeFileValues
  ) -> JSONValue? {
    let known: JSONValue?
    let location: SourceLocation
    switch value {
    case .literal(let written): return written
    // A handle is written by its name, which planning says of one read with `${…}`.
    case .word where schema.handleKind != nil: return nil
    case .word(let word): (known, location) = (wholeFileValue(word, values), word.location)
    case .expression(let expression):
      (known, location) = (wholeFileValue(expression, values), expression.location)
    }
    return known.flatMap {
      self.known(.value($0), schema: schema, slot: slot, at: location)
    }
  }
}

// The steps' own checks, those that need no plan.
extension Planning {
  private mutating func lintStep(
    _ instruction: any WrappaInstruction.Type, _ node: BoundStatement, _ place: WholeFilePlace,
    _ values: WholeFileValues
  ) async {
    let keyword = instruction.signature.keyword
    // ADD is only ever a build's.
    guard place.inBuild || keyword == "ADD" else { return }
    let context = PlanStepContext(
      request: request, access: access, folder: program.files[place.file].folder,
      at: node.syntax.location, commandHandled: true, lookups: lookups)
    switch keyword {
    case "ADD", "APP", "EDIT":
      guard let use = wholeFileUse(of: node, keyword, place, values),
        let made = made(instruction, use, at: node.syntax.location)
      else { return }
      await lintBody(keyword, of: node, place) { try await made.body(context) }
    case "RUN", "MOUNT":
      for mount in wholeFileMounts(node, values) {
        // One of a registered type, or with a registered scheme's path, is its handler's.
        guard let spec = try? MountSpec.parse(mount), spec.kind == .bind,
          spec.source?.contains("://") != true
        else { continue }
        await lintBody(keyword, of: node, place) { try await context.checkMount(spec) }
      }
    default:
      return
    }
  }

  /// What a step's own checks find. What a module's step reads is checked where the module
  /// is planned, or linted itself: whoever imports it needn't allow what they never use.
  private mutating func lintBody(
    _ keyword: String, of node: BoundStatement, _ place: WholeFilePlace,
    _ check: () async throws -> Void
  ) async {
    do {
      try await check()
    } catch let problem as Problem {
      let reads = ["path-not-allowed", "file-missing", "request-not-allowed"]
      if place.file == 0 || !reads.contains(problem.check) { problems.append(problem) }
    } catch {
      problems.append(
        Problem(
          check: "refused", message: "\(keyword): \(error)", location: node.syntax.location))
    }
  }

  /// A step's use as far as it's known without planning; nil when that's not enough to check
  /// it, or a path in the app isn't one, which is reported.
  private mutating func wholeFileUse(
    of node: BoundStatement, _ keyword: String, _ place: WholeFilePlace, _ values: WholeFileValues
  ) -> PlannedUse? {
    var use = PlannedUse(
      use: InstructionUse(options: [], arguments: []), options: [], arguments: [], foreign: [])
    let isAdd = keyword == "ADD"
    for option in node.options {
      // An editor's option.
      guard option.declared else { return nil }
      var value: JSONValue?
      if let given = option.value {
        value = wholeFileValue(
          given, schema: Self.schema(of: option, in: node), slot: "--\(option.name)", values)
        if value == nil {
          guard isAdd else { return nil }
          // Whatever it is, a checksum pins what's added; the others say nothing of it.
          guard option.name == "checksum" else { continue }
          value = .string(Self.someChecksum)
        }
      }
      use.use.options.append(.init(name: option.name, value: value))
      use.options.append(option.location)
    }
    for (index, argument) in node.arguments.enumerated() {
      let schema = Self.schema(of: argument)
      var value = wholeFileValue(
        argument.value, schema: schema, slot: argument.slot.name, values)
      // A registered scheme's path is resolved when it's planned.
      if let text = value?.stringValue, text.contains("://"),
        !(isAdd && index == 0 && Self.isWrappas(source: text))
      {
        value = nil
      }
      if value == nil {
        guard isAdd else { return nil }
        value = index == 0 ? "stage://unknown/unknown" : "unknown"
      }
      let before = problems.count
      let full = GivenPaths.fullForm(
        value!, meaning: schema.meaning, folder: program.files[place.file].folder
      ) {
        problems.append(Problem(check: "wrong-kind", message: $0, location: argument.location))
      }
      guard problems.count == before else { return nil }
      use.use.arguments.append(full)
      use.arguments.append(argument.location)
    }
    return use
  }

  private static let someChecksum = "sha256:" + String(repeating: "0", count: 64)

  /// Whether a source is one wrappa reads itself, not a registered scheme's.
  private static func isWrappas(source: String) -> Bool {
    Add.isDownload(source) || StagePath.split(source) != nil || StorePath.split(source) != nil
  }

  /// A `RUN`'s mounts, or a `MOUNT`'s one, those known without planning.
  private mutating func wholeFileMounts(_ node: BoundStatement, _ values: WholeFileValues)
    -> [JSONValue]
  {
    if case .keyword(let keyword) = node.meaning, keyword.name == "MOUNT" {
      var use = InstructionUse(options: [], arguments: [])
      for argument in node.arguments {
        guard let type = wholeFileValue(argument.value, schema: .text, slot: "type", values)
        else { return [] }
        use.arguments.append(type)
      }
      for option in node.options {
        guard let value = option.value else {
          use.options.append(.init(name: option.name, value: nil))
          continue
        }
        // Only its source is checked here, so what else isn't known doesn't matter.
        if let known = wholeFileValue(value, schema: .any, slot: "--\(option.name)", values) {
          use.options.append(.init(name: option.name, value: known))
        } else if option.name == "source" {
          return []
        } else if option.name == "target" {
          use.options.append(.init(name: option.name, value: "unknown"))
        }
      }
      return [use.mount]
    }
    let mounts = node.options.filter { $0.declared && $0.name == "mount" }.compactMap(\.value)
    var known = mounts.compactMap { wholeFileValue($0, schema: .any, slot: "--mount", values) }
    for mount in Self.withMounts(of: node) { known += wholeFileMounts(mount, values) }
    return known
  }
}
