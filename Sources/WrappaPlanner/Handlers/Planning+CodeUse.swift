import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What a code instruction's use sends its handler: its options and arguments, a value
/// only the launch knows marked `{"unknown": "<source text>"}`, each such text's
/// expression, and whether it's run as a process; and the same as its node in the plan
/// shows them.
struct CodeUseValues {
  var options: [JSONValue] = []
  var arguments: [JSONValue] = []
  var shownOptions: [PlannedStep.Option] = []
  var shownArguments: [JSONValue] = []
  var unknowns: [String: JSONValue] = [:]
  var process = false
  /// The SHA-256 of each path scheme's program that resolved one of its paths.
  var resolvedBy: [String] = []
  /// The unknowns given where a path's kind is taken, by their source text: checked for
  /// a scheme when the launch reaches them.
  var pathUnknowns: Set<String> = []
}

/// The instructions a code instruction's step or call may be, besides custom instructions
/// in its scope (docs/extensions/executable-handlers.md § "What it may call").
let codeStepInstructions: Set<String> = [
  "ADD", "RUN", "EDIT", "START", "STOP", "WAIT", "MOUNT", "UNMOUNT", "TRIGGER", "APP",
]

// A code instruction's use, planned: its handler asked for its steps, each planned where
// the use is (docs/extensions/executable-handlers.md § "When the build is planned").
extension Planning {
  /// The code instruction a use names, if it's one: its declaration and definition,
  /// which a `REGISTER` that failed has none of.
  func codeDefinition(named name: String) -> (id: DeclID, definition: Definition)? {
    guard case .some(.some(let (id, definition))) = definition(named: name),
      definition.code != nil
    else { return nil }
    return (id, definition)
  }

  /// A code instruction's use: in a build, its steps are added to the stage's, under its
  /// node unless they're all instructions (then expanded); in a launch, its nodes are
  /// returned.
  @discardableResult
  mutating func planCodeUse(_ node: BoundNode, code: (id: DeclID, definition: Definition)) async
    -> [PlannedStep]
  {
    let (id, definition, at) = (code.id, code.definition, node.syntax.location)
    let useName = node.syntax.keyword.uppercased()
    // docs/execution-model.md § "What may be computed when" - never recursive: a use
    // inside its own steps, directly or through others, is a cycle.
    if reportCycle(through: id, useName: useName, at: at) { return [] }
    guard case .signed(let implementation, let signature)? = definition.code else {
      if case .unsigned(_, let why)? = definition.code {
        problems.append(
          Problem(
            check: why.check,
            message: "\(useName) can't be planned: its program gave no signature: \(why.message)",
            location: at))
      }
      return []
    }
    guard var values = await codeUseValues(node, signature: signature) else { return [] }
    // docs/extensions/extension-protocol.md § "The `lint` phase" - lint without the inputs
    // asked the use already, with what it couldn't know marked.
    guard
      let answer = await describe(
        node, definition: definition, implementation: implementation, values: values)
    else { return [] }
    // docs/extensions/executable-handlers.md § "In a launch" - the app's copy is named by
    // the SHA-256 of the one file that runs: an artifact bundle's variant, not the bundle.
    let handler = Self.plannedHandler(implementation)
    guard case .array(let answered)? = answer["steps"] else {
      refuse(useName, "its handler answered with no steps", at: at)
      return []
    }
    let returned = checkedReturns(answer, signature: signature, steps: answered.count, at: at)
    let before = steps.count
    let problemsBefore = problems.count
    let outside = expansion
    expansion.via.append(useName)
    expansion.uses.append(at)
    expansion.expanding.append(id)
    expansion.code.insert(id)
    var launchSteps: [PlannedStep] = []
    var executes: [PlannedExecute] = []
    // docs/wrappfile/states-and-signals.md § "Arming a signal" - a code instruction run as
    // a process arms what its --monitor-process names with the process, while it runs:
    // its execute step marked as the process, in a build its step's signals, in a launch
    // its options, as a RUN's are.
    let monitored = values.process ? Self.monitoredSignals(of: node) : []
    var buildSignals: [StepSignal] = []
    if !monitored.isEmpty {
      if flow.inLaunch {
        let options = monitored.map {
          PlannedStep.Option(name: "monitor-process", value: ["value": .string($0)])
        }
        _ = checkLaunchStepSignals(useName, options, at: at)
      } else {
        let use = InstructionUse(
          options: monitored.map { .init(name: "monitor-process", value: .string($0)) },
          arguments: [])
        buildSignals = await stepSignals(useName, use, at: at, code: true) ?? []
      }
    }
    // docs/execution-model.md § "The top level and the tree" - where there's no tree, an
    // execute step is checked but skipped, and the use sets nothing: its sets say what
    // its step did.
    var skipped = false
    for (index, step) in answered.enumerated() {
      if step["execute"] != nil {
        guard
          var planned = await executeStep(
            step, useName: useName, handler: handler, values: &values, definition: definition)
        else { continue }
        executes.append(planned.execute!)
        let isProcess = values.process && planned.execute!.process
        if isProcess && flow.inLaunch {
          planned.options = monitored.map {
            PlannedStep.Option(name: "monitor-process", value: ["value": .string($0)])
          }
        }
        if !hasTree && !flow.inLaunch {
          skipped = true
          continue
        }
        if flow.inLaunch {
          launchSteps.append(planned)
        } else {
          if isProcess { signals.nextStepSignals = buildSignals }
          countStep(&planned)
          track(&planned, asName: nil)
          steps.append(planned)
        }
      } else if let bound = codeStep(
        step, index: index, of: useName, definition: definition,
        asName: returned == index ? node.syntax.asName?.literal : nil)
      {
        if flow.inLaunch {
          launchSteps += await launchNode(bound)
        } else {
          await planNode(bound)
        }
      }
    }
    expansion = outside
    placeProblems(from: problemsBefore, at: at, useName: useName)
    checkProcessStep(values: values, executes: executes, useName: useName, at: at)
    if !skipped {
      applySets(answer["sets"], definition: definition, useName: useName, at: at)
    }
    declareCodeSignals(answer["signals"], definition: definition, useName: useName, at: at)
    attachCodeSignals(
      answer["signals"], definition: definition, useName: useName, launchSteps: &launchSteps,
      from: before)
    await planHeldLaunchOns()
    guard !executes.isEmpty, !skipped else { return launchSteps }
    return codeUseNode(
      useName, values: values, handler: handler, at: at, launchSteps: launchSteps, from: before)
  }

  /// The use's options and arguments as sent, each worked out where the use is, a path
  /// written in full; a value only a launch knows marked unknown. Nil when one isn't
  /// known (lint without the inputs, or a value whose problem was reported).
  mutating func codeUseValues(_ node: BoundNode, signature: CodeSignature) async
    -> CodeUseValues?
  {
    var values = CodeUseValues()
    let wrappas = Set(CodeSignature.wrappasOptions.map(\.name))
    for option in node.options where option.declared {
      // docs/extensions/extension-protocol.md § "The actions" - the options wrappa handles
      // aren't among them: a use run as a process is given `process` instead.
      if wrappas.contains(option.name) {
        if option.name == "monitor-process" { values.process = true }
        continue
      }
      guard let given = option.value else {
        values.options.append(["name": .string(option.name)])
        values.shownOptions.append(.init(name: option.name, value: nil))
        continue
      }
      let slot = signature.slots.first { $0.role == .option && $0.name == option.name }
      let schema = slot.map { $0.repeats ? ($0.schema.items ?? .any) : $0.schema } ?? .any
      guard
        let (sent, shown) = await codeValue(
          given, schema: schema, slot: "--\(option.name)", at: option.location, &values)
      else { return nil }
      values.options.append(["name": .string(option.name), "value": sent])
      values.shownOptions.append(.init(name: option.name, value: shown))
    }
    for argument in node.arguments {
      let schema =
        argument.slot.variadic ? (argument.slot.schema.items ?? .any) : argument.slot.schema
      guard
        let (sent, shown) = await codeValue(
          argument.value, schema: schema, slot: argument.slot.name, at: argument.location,
          &values)
      else { return nil }
      values.arguments.append(sent)
      values.shownArguments.append(shown)
    }
    return values
  }

  /// A value as sent, and as the plan shows it: in a launch, tagged.
  private mutating func codeValue(
    _ value: BoundValue, schema: Schema, slot: String, at location: SourceLocation,
    _ values: inout CodeUseValues
  ) async -> (JSONValue, JSONValue)? {
    var given = evaluated(value)
    // docs/wrappfile/paths.md § "Where a path can have a scheme" - a path's kind resolved
    // through the schemes visible here before it's written in full, never read as a
    // relative path named `foo:`.
    if case .value(let known) = given {
      flow.valueResolvedBy = []
      guard let schemed = await schemesResolved(known, schema: schema, at: location) else {
        return nil
      }
      given = .value(schemed)
      for sha256 in flow.valueResolvedBy where !values.resolvedBy.contains(sha256) {
        values.resolvedBy.append(sha256)
      }
    }
    let worked = resolved(given, schema, at: location)
    switch worked {
    case .value(let known):
      if let problem = schema.problem(with: known) {
        problems.append(
          Problem(check: "wrong-kind", message: "\(slot): \(problem)", location: location))
        return nil
      }
      return (known, flow.inLaunch ? ["value": known] : known)
    case .reached(let expression) where flow.inLaunch:
      // docs/extensions/extension-protocol.md § "At launch" - a value only the launch knows
      // is marked unknown, and the plan records its expression.
      let text = Self.sourceText(value)
      values.unknowns[text] = expression
      if Self.holdsPath(schema) { values.pathUnknowns.insert(text) }
      return (["unknown": .string(text)], ["expression": expression])
    case .reached:
      _ = known(worked, schema: schema, slot: slot, at: location)
      return nil
    case .unknown:
      return nil
    }
  }

  /// A value as written, `${…}` kept: what an unknown's marker holds.
  static func sourceText(_ value: BoundValue) -> String {
    switch value {
    case .literal(let value): value.stringValue ?? value.jsonText
    case .expression(let expression): expression.text
    case .word(let word):
      word.pieces.map { piece in
        switch piece {
        case .text(let text): text
        case .value(let expression): "${\(expression.text)}"
        }
      }.joined()
    }
  }

  /// `describe` in `plan`, its `context` what this step has
  /// (docs/extensions/extension-protocol.md § "The actions"). Its failure is reported at
  /// the use.
  private mutating func describe(
    _ node: BoundNode, definition: Definition, implementation: HandlerImplementation,
    values: CodeUseValues
  ) async -> JSONValue? {
    let at = node.syntax.location
    let useName = node.syntax.keyword.uppercased()
    var context: [String: JSONValue] = [
      "used-in": flow.inLaunch ? "launch" : "build",
      "stage": flow.inLaunch ? .null : stage.map { .string(graph.stages[$0]!.display) } ?? .null,
      "folder": .string(Self.folderText(folder)),
    ]
    // A launch's platform, states and processes are known only when it's opened; but a
    // module's own states, which only its handlers set, are known when planned
    // (docs/extensions/extension-protocol.md § "The actions" - context).
    if !flow.inLaunch {
      context["platform"] = [
        "arch": .string(request.mac.arch), "macos": .string(request.mac.macos),
      ]
      context["states"] = .object(codeStates(definition))
      context["alive"] = .array(codeAlive(useName))
    } else if program.files.indices.contains(definition.file),
      program.files[definition.file].isModule
    {
      context["states"] = .object(codeStates(definition))
    }
    var properties: [String: JSONValue] = [
      "instruction": .string(useName), "options": .array(values.options),
      "arguments": .array(values.arguments), "context": .object(context),
    ]
    if values.process { properties["process"] = ["started-by": "instruction"] }
    return await ask(
      implementation, action: "describe", phase: .plan, name: definition.name,
      properties: properties, useName: useName, at: at)
  }

  /// Asks a handler, a failure reported at the use.
  mutating func ask(
    _ implementation: HandlerImplementation, provider: Provider = .instruction, action: String,
    phase: ProtocolPhase, name: String?, properties: [String: JSONValue], useName: String,
    at location: SourceLocation
  ) async -> JSONValue? {
    guard let handlers = request.handlers else {
      problems.append(
        Problem(
          check: "handler-failed",
          message: "\(useName): nothing asks executable handlers here", location: location))
      return nil
    }
    do {
      return try await handlers.ask(
        implementation, provider: provider, action: action, phase: phase, name: name,
        properties: properties)
    } catch let failure as HandlerFailure {
      problems.append(Problem(check: failure.check, message: failure.message, location: location))
    } catch {
      problems.append(
        Problem(
          check: "handler-failed",
          message: "\(useName): the handler \(implementation.shown) couldn't be asked: \(error)",
          location: location))
    }
    return nil
  }

  /// A folder's path, without a trailing `/`.
  static func folderText(_ folder: URL) -> String {
    let path = folder.path(percentEncoded: false)
    return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
  }

  /// The states as they stand, named as where the handler was registered: a module's own
  /// by their short names, the Wrappfile's as it names them
  /// (docs/extensions/executable-handlers.md § "When the build is planned").
  func codeStates(_ definition: Definition) -> [String: JSONValue] {
    codeStates(file: definition.file)
  }

  /// The states as they stand, named as in the file a handler was registered in.
  func codeStates(file: Int) -> [String: JSONValue] {
    let isModule = program.files.indices.contains(file) && program.files[file].isModule
    let names = isModule ? instances[file]?.names ?? [:] : scope.names
    var states: [String: JSONValue] = [:]
    for (key, entry) in names {
      guard let name = Self.stateName(key), !(isModule && name.contains("::")) else { continue }
      if case .value(let value)? = scope.states[entry.id]?.value { states[name] = value }
    }
    return states
  }

  /// `returns`: given when, and only when, the signature returns a handle, the place of a
  /// step in `steps` (docs/extensions/extension-protocol.md § "The actions").
  private mutating func checkedReturns(
    _ answer: JSONValue, signature: CodeSignature, steps count: Int, at location: SourceLocation
  ) -> Int? {
    let given = answer["returns"]
    guard signature.returns != nil else {
      if let given, given != .null {
        problems.append(
          Problem(
            check: "refused",
            message: "its handler answered returns, but its signature returns no handle",
            location: location))
      }
      return nil
    }
    guard let index = given?.intValue, index >= 0, index < count else {
      problems.append(
        Problem(
          check: "refused",
          message: "its signature returns a handle, so its answer says which of its \(count) "
            + "steps makes it, with returns", location: location))
      return nil
    }
    return index
  }

  /// `sets`: each state's new value, as a `SET` after the use's steps, a module's handler
  /// naming its module's states by their short names
  /// (docs/extensions/extension-protocol.md § "The actions").
  private mutating func applySets(
    _ sets: JSONValue?, definition: Definition, useName: String, at location: SourceLocation
  ) {
    guard let sets = sets?.objectValue else { return }
    let isModule =
      program.files.indices.contains(definition.file)
      && program.files[definition.file].isModule
    for (name, value) in sets.sorted(by: { $0.key < $1.key }) {
      // docs/wrappfile/states-and-signals.md § "States" - a module's states are its own,
      // which a SET elsewhere can't change, so a handler sets a state by its name alone: a
      // module's handler its own module's, the Wrappfile's one declared where it's used
      // (docs/extensions/extension-protocol.md § "The actions" - sets).
      let id: DeclID? =
        name.contains("::")
        ? nil
        : isModule
          ? instances[definition.file]?.names[NameKey.value([], "state", name)]?.id
          : scope.declaration([], "state", name)
      guard let id, let state = scope.states[id] else {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: name.contains("::")
              ? "\(useName) sets the state \(name), a module's, which only that module's own "
                + "handlers set, naming it by its name alone"
              : "\(useName) sets the state \(name), which isn't declared where it's used",
            location: location))
        continue
      }
      let old = state.value
      scope.states[id]?.value = checked(
        .value(value), state.schema, "\(useName) sets \(name)", at: location)
      stateSet(id, from: old)
    }
  }
}
