import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A launch's steps and declarations, their values tagged: docs/formats/plan.md
// § "Its schema", docs/wrapp/instructions/launch.md § "The block form".
extension Planning {
  /// A bound value, tagged.
  mutating func launchValue(_ value: BoundValue, slot: SlotDeclaration? = nil) -> JSONValue? {
    let schema = slot.map { $0.repeats || $0.variadic ? ($0.schema.items ?? .any) : $0.schema }
    return tagged(slotted(evaluated(value), schema))
  }

  /// Its options, each value tagged; nil when one fails.
  mutating func launchOptions(_ node: BoundStatement, runners: Bool = false) -> [PlannedStatement
    .Option]?
  {
    var options: [PlannedStatement.Option] = []
    var failed = false
    for option in node.options {
      // docs/extensions/extension-points.md § "Its options" - a RUN's or START's options
      // RUN doesn't have are its command runner's.
      if !option.declared && runners { continue }
      // docs/wrapp/instructions/edit.md § "EDIT" - an option no editor takes is an error
      // (a registered editor's edit was planned before this).
      guard option.declared else {
        let keyword = node.syntax.keyword.uppercased()
        problems.append(
          Problem(
            check: "unknown-option",
            message: keyword == "EDIT"
              ? "EDIT --\(option.name): no editor in the launch takes it"
              : "\(keyword) has no option --\(option.name)", location: option.location))
        failed = true
        continue
      }
      guard let given = option.value else {
        options.append(.init(name: option.name, value: nil))
        continue
      }
      let slot = node.form?.slots.first { $0.role == .option && $0.name == option.name }
      guard let value = launchValue(given, slot: slot) else {
        failed = true
        continue
      }
      options.append(.init(name: option.name, value: value))
    }
    return failed ? nil : options
  }

  /// A launch's `CONST`, `STATE` or `SET`: a node the app runs, with its `value`; what it
  /// declares is the launch's own, read below it in the launch, known when planned at the
  /// launch's top, read when reached in a block.
  mutating func launchDeclaration(_ node: BoundStatement, _ keyword: String) -> PlannedStatement? {
    let syntax = node.syntax
    guard let name = Self.name(of: syntax), let options = launchOptions(node) else { return nil }
    var value = syntax.assignment.map { evaluate($0) }
    if value == .unknown { return nil }
    let location = syntax.location
    // docs/formats/plan.md § "A launch's nodes" - the kind a value set when reached is
    // checked against, as the launcher can't read the declaration.
    var declaredSchema: Schema?
    if keyword == "SET" {
      guard let id = scope.declaration([], "state", name), let state = scope.states[id] else {
        let lookup = Lookup(modules: [], namespace: "state", name: name, path: [])
        problems.append(scope.undeclared(lookup, at: location))
        return nil
      }
      if let given = value {
        value = self.given(given, state.schema, "SET \(name)", at: location)
      }
      if value == .unknown {
        return nil
      }
      declaredSchema = state.schema
    } else {
      if declaresInLoop(keyword, at: location) { return nil }
      let namespace = keyword.lowercased()
      guard !isDeclared(namespace, name) else {
        problems.append(
          Problem(
            check: "declared-twice",
            message: "\(namespace).\(name) is declared already: a launch starts from the "
              + "build's end, and nothing is declared twice", location: location))
        return nil
      }
      let schema = kind(of: syntax, keyword, value: value).schema
      if let given = value { value = self.given(given, schema, "\(keyword) \(name)", at: location) }
      if value == .unknown {
        return nil
      }
      declaredSchema = schema
      let id = declID(location)
      scope.names[NameKey.value([], namespace, name)] = NameEntry(id: id)
      if keyword == "CONST" {
        let known = flow.launchBlocks == 0 && { if case .value? = value { true } else { false } }()
        scope.consts[id] =
          known ? value! : .reached(["read": .string(scope.readPrefix + "const.\(name)")])
      } else {
        scope.states[id] = Scope.StateSlot(schema: schema, value: .reached(["read": "launch"]))
      }
    }
    var planned = PlannedStatement(
      keyword: keyword, options: options,
      arguments: [
        ["value": .string(keyword == "CONST" ? scope.readPrefix + name : stateLaunchName(name))]
      ],
      at: location,
      via: expansion.via)
    planned.value = value.flatMap { tagged($0, kind: declaredSchema) }
    planned.schema = declaredSchema?.json
    return planned
  }

  /// A step in a launch (`RUN`, `START`), its values tagged: a raw command's read parts too, the
  /// command itself staying `{"command": […]}`.
  mutating func launchStep(_ node: BoundStatement, _ keyword: String) async -> PlannedStatement? {
    let isCommand = keyword == "RUN" || keyword == "START"
    guard let options = launchOptions(node, runners: isCommand) else { return nil }
    var arguments: [JSONValue] = []
    for argument in node.arguments {
      guard let value = launchValue(argument.value, slot: argument.slot) else { return nil }
      arguments.append(value)
    }
    var parts: [WrappaExtensionKit.RawCommand.Part]?
    var outcome: RunnerOutcome?
    var attached: [PlannedHandling] = []
    if let raw = node.syntax.raw {
      parts = launchRawParts(raw)
      guard let written = parts else { return nil }
      // docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER" - in a LAUNCH
      // block, a value only the launch knows is asked about as written, and a rewrite
      // keeps it so.
      if isCommand {
        guard var given = runnerOptions(node, declared: nil),
          let mounts = await launchWithMounts(node)
        else { return nil }
        given += mounts.map(\.sent)
        attached = mounts.compactMap(\.typed)
        guard
          let asked = await planRunners(
            keyword, command: Self.launchCommand(raw, parts: written), given: given,
            asName: node.syntax.asName?.literal, hearsProcess: Self.hearsItsProcess(node),
            at: node.syntax.location)
        else { return nil }
        if asked.handling == nil, !(await checkLaterLines(raw, keyword: keyword)) { return nil }
        outcome = asked
        if !asked.rewrittenBy.isEmpty { parts = asked.command.parts }
      }
      arguments.append(WrappaExtensionKit.RawCommand(parts: parts!, isBlock: raw.block != nil).json)
    }
    guard checkLaunchStepSignals(keyword, options, at: node.syntax.location) else { return nil }
    // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a RUN's mount of a
    // registered type is its type's place and remove steps, around it.
    guard let typed = keyword == "RUN" ? await planTypeMounts("RUN", node) : [] else { return nil }
    var planned = PlannedStatement(
      keyword: keyword, options: options, arguments: arguments, at: node.syntax.location,
      via: expansion.via)
    if isCommand {
      planned.rewrittenBy = outcome?.rewrittenBy ?? []
      if let handling = outcome?.handling {
        planned.handledBy = [handling]
        planned.launchPrograms = []
      } else {
        planned.launchPrograms = Self.launchPrograms(parts ?? [], options: options).map(\.json)
      }
    }
    planned.handledBy = typed.map(\.handling) + attached + planned.handledBy
    if isCommand { planned.launchWith = await launchWith(node) }
    return planned
  }

  /// The programs a launch's command uses, as written: its first word and its `--uses`,
  /// by a build's rule (docs/formats/plan.md § "A launch's nodes" - a launch's `programs`).
  /// A first word or `--uses` that reads a value known only when reached isn't known
  /// here: the launcher works it out, and looks for it, when it reaches the step.
  static func launchPrograms(
    _ parts: [WrappaExtensionKit.RawCommand.Part], options: [PlannedStatement.Option]
  ) -> [WrittenProgram] {
    // A value known only when reached stands as a character no command holds, quoted where
    // it stands, so a first word holding it is seen to be unknown.
    let unknown = "\u{1}"
    let known = parts.map { part -> WrappaExtensionKit.RawCommand.Part in
      guard case .value(let tagged, let quoting) = part else { return part }
      return .value(tagged["value"] ?? .string(unknown), quoting: quoting)
    }
    let command = try? WrappaExtensionKit.RawCommand(parts: known).shellText()
    let uses = options.filter { $0.name == "uses" }.compactMap { $0.value?["value"]?.stringValue }
    return WrittenProgram.used(command: command, uses: uses).filter {
      !$0.name.contains(unknown)
    }
  }

  /// A raw command's parts in a launch: each `${…}` tagged, one known when planned checked
  /// as a build's is (docs/wrapp/syntax.md § "A raw command").
  mutating func launchRawParts(_ raw: WrappaSyntax.RawCommand)
    -> [WrappaExtensionKit.RawCommand.Part]?
  {
    var parts: [WrappaExtensionKit.RawCommand.Part] = []
    var failed = false
    for (index, part) in raw.parts.enumerated() {
      switch part {
      case .text(let text): parts.append(.text(text))
      case .value(let expression, let quoting):
        let quoted = WrappaExtensionKit.RawCommand.Quoting(rawValue: quoting.rawValue) ?? .none
        let value = evaluate(expression)
        if case .value(let known) = value,
          let problem = Self.unquotable(known, quoted)
            ?? Self.listGlued(known, at: index, in: raw.parts)
        {
          problems.append(
            Problem(check: "value-not-quotable", message: problem, location: expression.location))
          failed = true
          continue
        }
        guard let tagged = tagged(value) else {
          failed = true
          continue
        }
        parts.append(.value(tagged, quoting: quoted))
      }
    }
    return failed ? nil : parts
  }
}
