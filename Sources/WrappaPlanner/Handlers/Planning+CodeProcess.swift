import WrappaExtensionKit
import WrappaSyntax

/// What a code instruction's use run as a process arms with it: in a launch, the options
/// its process step carries; in a build, its step's signals.
struct CodeProcessSignals {
  var options: [PlannedStatement.Option] = []
  var build: [StepSignal] = []
}

extension Planning {
  /// The use's options and arguments as sent, each worked out where the use is, a path
  /// written in full; a value only a launch knows marked unknown. Nil when one isn't
  /// known (lint without the inputs, or a value whose problem was reported).
  mutating func codeUseValues(_ node: BoundStatement, signature: CodeSignature) async
    -> CodeUseValues?
  {
    var values = CodeUseValues()
    values.process = needsProcess(node, events: signature.events)
    let wrappas = Set(CodeSignature.wrappasOptions.map(\.name))
    for option in node.options where option.declared {
      // docs/extensions/protocol/actions.md § "The actions" - the options wrappa handles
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

  /// What a use given `--monitor-process` arms with its process, checked: what its
  /// --monitor-process names, armed with the process while it runs, as a RUN's are.
  /// - docs/wrapp/states-and-signals.md § "Arming a signal"
  mutating func codeProcessSignals(
    _ node: BoundStatement, values: CodeUseValues, useName: String, at: SourceLocation
  ) async -> CodeProcessSignals {
    let monitored = values.process ? Self.monitoredSignals(of: node) : []
    guard !monitored.isEmpty else { return CodeProcessSignals() }
    if flow.inLaunch {
      let options = monitored.map {
        PlannedStatement.Option(name: "monitor-process", value: ["value": .string($0)])
      }
      _ = checkLaunchStepSignals(useName, options, at: at)
      return CodeProcessSignals(options: options)
    }
    let use = InstructionUse(
      options: monitored.map { .init(name: "monitor-process", value: .string($0)) },
      arguments: [])
    return CodeProcessSignals(
      build: await stepSignals(
        useName, use, at: at, code: true, asName: node.syntax.asName?.literal) ?? [])
  }

  /// The execute step that's the use's process, marked with what it arms: in a launch,
  /// its options; in a build, the signals its step is counted with.
  mutating func markProcess(
    _ planned: inout PlannedStatement, _ process: CodeProcessSignals, values: CodeUseValues
  ) {
    guard values.process, planned.execute?.process == true else { return }
    if flow.inLaunch {
      planned.options = process.options
    } else {
      signals.nextStepSignals = process.build
    }
  }

  /// A use's `WITH`'s `ON`s, planned for its execute step counted next, where the use is
  /// written rather than inside its steps. Nothing's planned unless it `hears`, which is
  /// false once one is wrong, so it's reported for one step only.
  mutating func planUseWith(
    _ node: BoundStatement, for planned: inout PlannedStatement, outside: Expansion,
    _ hears: inout Bool
  ) async {
    guard hears else { return }
    let inside = expansion
    expansion = outside
    planned.with = await planWithListeners(node)
    expansion = inside
    hears = planned.with != nil
  }

  /// A use's `WITH` checked by lint where the use can't be planned: what it hears is
  /// known without that (docs/cli/lint.md § "What it checks").
  mutating func checkWithWhenLinted(_ node: BoundStatement) async {
    if scope.lint { await checkWith(node) }
  }

  /// A use's `WITH` checked, where no execute step hears it: its problems are all that's
  /// kept.
  mutating func checkWith(_ node: BoundStatement) async {
    guard !Self.withBody(of: node).isEmpty else { return }
    var trial = self
    if flow.inLaunch {
      _ = await trial.launchWith(node)
    } else {
      _ = await trial.planWithListeners(node)
    }
    problems = trial.problems
    warnings = trial.warnings
    unchecked = trial.unchecked
  }
}
