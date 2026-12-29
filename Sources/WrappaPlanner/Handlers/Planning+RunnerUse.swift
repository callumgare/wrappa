import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A command runner's part in a `RUN`: its options, and the steps of one that
// runs the command itself (docs/extensions/extension-points.md § "Its forms", § "Its options";
// docs/extensions/protocol/actions.md § "Running a command").
extension Planning {

  /// A `RUN`'s command asked about, and its options the runner's: its rewrites, and the
  /// steps of a runner that runs it itself. Nil when that fails, which is reported.
  /// `hearsProcess` is whether its `WITH` hears the command's process; `detached`, whether
  /// it's a `RUN --detach`. `given` is the use's options as planned, in the order written, each a
  /// wrappa's own option RUN has with its value, or a foreign one, the runner's.
  mutating func planRunners(
    _ keyword: String, command: RunnerCommand, given: [RunnerOption], detached: Bool,
    asName: String?, hearsProcess: Bool, at location: SourceLocation
  ) async -> RunnerOutcome? {
    guard let resolution = await resolveCommand(command, keyword: keyword, at: location) else {
      return nil
    }
    var outcome = RunnerOutcome(rewrittenBy: resolution.rewrittenBy, command: resolution.command)
    let foreign = given.filter { !$0.wrappas }
    guard let registration = resolution.handler else {
      // docs/extensions/extension-points.md § "Its options" - one given to a command no
      // runner runs itself fails the plan.
      for option in foreign {
        let rewritten =
          resolution.rewrittenBy.isEmpty
          ? ""
          : ", and \(resolution.rewrittenBy.joined(separator: " and ")) only rewrote it"
        problems.append(
          Problem(
            check: "unknown-option",
            message: "\(keyword) has no option --\(option.name), and no command runner runs "
              + "\(resolution.command.flat) itself, to take it\(rewritten)",
            location: option.location))
      }
      return foreign.isEmpty ? outcome : nil
    }
    let process = detached || hearsProcess
    // Written out: a bare `nil` here would be a JSON null.
    let started: JSONValue? =
      process ? .some(Self.startedByRun(detached: detached, asName: asName)) : .none
    if registration.implementation == nil {
      guard
        let handling = await blockHandling(
          registration, keyword: keyword, resolution: resolution, given: given,
          process: process, at: location)
      else { return nil }
      outcome.handling = handling
    } else {
      guard
        let handling = await programHandling(
          registration, keyword: keyword, command: resolution.command, given: given,
          process: started,
          at: location)
      else { return nil }
      outcome.handling = handling
    }
    return outcome
  }

  /// A `RUN`'s option, as a runner is given it.
  struct RunnerOption {
    var name: String
    /// As sent: the value, or `{"unknown": …}` for one only the launch knows; nil for one
    /// given bare.
    var sent: JSONValue?
    /// As planning knows it, for a block's `PARAM`.
    var value: Evaluated
    /// Its text, for one of the runner's own written with no `${…}`.
    var literal: String?
    var location: SourceLocation
    /// Whether it's one of `RUN`'s own.
    var wrappas: Bool
  }

  /// A use's options in the order written: `RUN`'s own as planned (`values`, in order),
  /// the rest worked out where the use is; nil when one fails, which is reported.
  mutating func runnerOptions(_ node: BoundStatement, declared values: [JSONValue?]?)
    -> [RunnerOption]?
  {
    var options: [RunnerOption] = []
    var declaredIndex = 0
    var failed = false
    for option in node.options {
      if option.declared, let values {
        let value = declaredIndex < values.count ? values[declaredIndex] : nil
        declaredIndex += 1
        options.append(
          RunnerOption(
            name: option.name, sent: value, value: value.map(Evaluated.value) ?? .value(true),
            location: option.location, wrappas: true))
        continue
      }
      guard let given = option.value else {
        options.append(
          RunnerOption(
            name: option.name, sent: nil, value: .value(true), location: option.location,
            wrappas: option.declared))
        continue
      }
      let worked = evaluated(given)
      let literal: String? =
        if !option.declared, case .literal(let text) = given { text.stringValue } else { nil }
      switch worked {
      case .value(let known):
        options.append(
          RunnerOption(
            name: option.name, sent: known, value: worked, literal: literal,
            location: option.location, wrappas: option.declared))
      case .reached where flow.inLaunch:
        options.append(
          RunnerOption(
            name: option.name, sent: ["unknown": .string(Self.sourceText(given))], value: worked,
            location: option.location, wrappas: option.declared))
      case .reached, .unknown:
        _ = known(worked, schema: .any, slot: "--\(option.name)", at: option.location)
        failed = true
      }
    }
    return failed ? nil : options
  }

  /// A block runner's steps, planned in the `RUN`'s place, given `${handler.command}`,
  /// `${handler.rest}` and its `PARAM`s; the `RUN`'s `--uses` and `--network` added to each
  /// `RUN` among them (docs/extensions/extension-points.md § "Its forms").
  private mutating func blockHandling(
    _ registration: Registration, keyword: String, resolution: RunnerResolution,
    given: [RunnerOption], process: Bool, at location: SourceLocation
  ) async -> PlannedHandling? {
    let definition = Definition(
      name: "the command runner \(registration.by)", node: registration.node,
      file: registration.file, names: scope.names, params: registration.params)
    let kinds = paramKinds(of: definition)
    var failed = false
    var givenParams: [String: (Evaluated, SourceLocation)] = [:]
    for option in given where !option.wrappas {
      guard let kind = kinds[option.name] else {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "\(keyword) --\(option.name): neither \(keyword) nor the command runner "
              + "\(registration.by), which runs \(resolution.command.flat), takes it",
            location: option.location))
        failed = true
        continue
      }
      // docs/wrapp/types.md § "A value in a word" - read by its `PARAM`'s kind.
      let value = option.literal.map { .value(Kinds.read($0, as: kind)) } ?? option.value
      givenParams[option.name] = (
        resolved(value, kind, at: option.location), option.location
      )
    }
    if failed { return nil }
    // docs/extensions/executable-handlers.md § "As a process" - a process is its handler's
    // to start, saying which program it started, which a block can't.
    if process {
      problems.append(
        Problem(
          check: "not-one-process-step",
          message: "\(keyword) \(resolution.command.flat) is run as a process, which only an "
            + "executable handler can run, saying which program it started: the command "
            + "runner \(registration.by) is a block", location: location))
      return nil
    }
    if flow.runnersPlanning.contains(registration.seq) {
      problems.append(
        Problem(
          check: "handler-cycle",
          message: "the command runner \(registration.by)'s steps run a command it runs itself: "
            + resolution.command.flat, location: location))
      return nil
    }
    let values: [String: Evaluated] = [
      "command": resolution.command.evaluated,
      "rest": resolution.command.dropping(resolution.matched).evaluated,
    ]
    let added = given.filter { $0.wrappas && ["uses", "network"].contains($0.name) }.map {
      InstructionUse.GivenOption(name: $0.name, value: $0.sent)
    }
    let saved = (flow.runOptionsAdded, flow.runnersPlanning)
    let use = (flow.handlings, flow.resolvedBy, flow.rewrittenBy)
    defer { (flow.handlings, flow.resolvedBy, flow.rewrittenBy) = use }
    flow.runOptionsAdded = added
    flow.runnersPlanning.append(registration.seq)
    var made: [PlannedStatement]
    let found: [Problem]
    let worked = params(of: definition, given: givenParams)
    if flow.inLaunch {
      (made, found) = await launchBlock(registration, given: values, params: worked)
    } else {
      (made, found) = await plannedBlock(registration, given: values, params: worked)
      // docs/formats/plan.md § "Handlers a step uses" - a command runner's block's PARAMs
      // first among its statements, each with the value the RUN gave it.
      made = runnerParams(registration.node.body ?? [], values: worked) + made
    }
    (flow.runOptionsAdded, flow.runnersPlanning) = saved
    problems += found
    guard found.isEmpty else { return nil }
    return Self.lifted(
      PlannedHandling(point: .commandRunner, by: registration.by, handler: nil, steps: made))
  }

  /// A runner block's `PARAM`s as a use gives them, each worked out while planning, with
  /// its value as its `result`.
  private func runnerParams(_ body: [BoundStatement], values: [String: Evaluated])
    -> [PlannedStatement]
  {
    body.prefix { $0.syntax.keyword.uppercased() == "PARAM" }.map { param in
      var result: JSONValue?
      if let name = ParamLine(param.syntax).name, case .value(let value)? = values[name] {
        result = value
      }
      return .planned(
        keyword: "PARAM", written: writtenLine(param), at: param.syntax.location,
        via: expansion.via, result: result)
    }
  }

  /// A block's steps in a launch, as launch nodes, given its `${handler.…}` and params.
  private mutating func launchBlock(
    _ registration: Registration, given values: [String: Evaluated],
    params: [String: Evaluated]
  ) async -> (steps: [PlannedStatement], problems: [Problem]) {
    let saved = (scope.handler, scope.file, scope.params, scope.event)
    scope.event = nil
    let problemsBefore = problems.count
    scope.handler = values
    scope.file = registration.file
    scope.params = params
    let made = await launchNodes(registration.node.body ?? [])
    (scope.handler, scope.file, scope.params, scope.event) = saved
    let found = Array(problems[problemsBefore...])
    problems.removeSubrange(problemsBefore...)
    return (made, found)
  }

  /// An executable runner's steps for a command it runs itself: `describe`, given the
  /// command, the use's options and, for one run as a process, what starts it; its steps
  /// planned as a code instruction's are, in the use's place
  /// (docs/extensions/protocol/actions.md § "Running a command").
  private mutating func programHandling(
    _ registration: Registration, keyword: String, command: RunnerCommand,
    given: [RunnerOption], process: JSONValue?, at location: SourceLocation
  ) async -> PlannedHandling? {
    let implementation = registration.implementation!
    let useName = "\(keyword) (run by \(registration.by))"
    var options: [JSONValue] = []
    var values = CodeUseValues()
    for option in given where !option.wrappas || Self.runnerGivenOptions.contains(option.name) {
      var json: [String: JSONValue] = ["name": .string(option.name)]
      if let sent = option.sent { json["value"] = sent }
      options.append(.object(json))
      if case .reached(let expression) = option.value, let text = option.sent?["unknown"] {
        values.unknowns[text.stringValue ?? ""] = expression
      }
    }
    for piece in command.pieces {
      if case .unknown(let source, let part) = piece, case .value(let tagged, _) = part {
        values.unknowns[source] = tagged["expression"] ?? tagged
      }
    }
    var properties: [String: JSONValue] = [
      "command": command.sent, "options": .array(options),
      "context": .object(runnerContext(registration)),
    ]
    if let process {
      values.process = true
      properties["process"] = process
    }
    // docs/extensions/protocol/actions.md § "The `lint` phase" - lint plans its target in
    // the plan phase; a build's use whose options read an input lint wasn't given is
    // asked in the lint phase instead, as what it reads isn't known (a build's command
    // reading one is never asked about).
    let phase: ProtocolPhase =
      scope.lint && !flow.inLaunch && !values.unknowns.isEmpty ? .lint : .plan
    guard
      let answer = await ask(
        implementation, provider: .commandRunner, action: "describe",
        phase: phase, name: nil, properties: properties, useName: useName,
        at: location)
    else { return nil }
    // docs/extensions/protocol/actions.md § "The `lint` phase" - in lint it answers a
    // check's answer, not steps: fine, or unchecked.
    if phase == .lint, answer["statements"]?.arrayValue == nil {
      return PlannedHandling(point: .commandRunner, by: registration.by, handler: nil, steps: [])
    }
    guard case .array(let answered)? = answer["statements"] else {
      refuse(useName, "its handler answered with no statements", at: location)
      return nil
    }
    // docs/extensions/protocol/actions.md § "The actions" - a describe's warnings, in
    // the plan too.
    handlerWarnings(answer, implementation: implementation, useName: useName, at: location)
    let handler = Self.plannedHandler(implementation)
    guard
      let made = await plannedHandlerAnswer(
        answered, keyword: keyword, provider: .commandRunner, registration: registration,
        handler: handler,
        values: &values, useName: useName, at: location)
    else { return nil }
    let executes = made.compactMap(\.execute)
    if values.process && (executes.count != 1 || !executes[0].process) {
      problems.append(
        Problem(
          check: "not-one-process-step",
          message: "\(keyword) \(command.flat) is run as a process, so its runner "
            + "(\(registration.by)) answers with one execute step marked as the process: it "
            + "answered with \(executes.count) execute step\(executes.count == 1 ? "" : "s"), "
            + "\(executes.count { $0.process }) marked", location: location))
      return nil
    }
    return Self.lifted(
      PlannedHandling(point: .commandRunner, by: registration.by, handler: handler, steps: made))
  }

  /// The `process` a `describe` is given for a `RUN` run as a process: a `RUN --detach`,
  /// or one whose `WITH` hears it
  /// (docs/extensions/protocol/actions.md § "The actions" - `process`).
  static func startedByRun(detached: Bool, asName: String?) -> JSONValue {
    guard detached else { return ["started-by": "RUN"] }
    return [
      "started-by": "RUN", "detached": true, "as": asName.map(JSONValue.string) ?? .null,
    ]
  }

  /// A runner's handling, the stores and stages its steps and their calls reach its own,
  /// so its `RUN`'s step's: they're part of it, run with its context
  /// (docs/extensions/extension-points.md § "Its forms").
  static func lifted(_ handling: PlannedHandling) -> PlannedHandling {
    var handling = handling
    for step in handling.allSteps {
      handling.stores.merge(step.storesReached) { first, _ in first }
      handling.stageSources.merge(step.stageSourcesReached) { first, _ in first }
    }
    return handling
  }

  /// A runner's or editor's answered steps, planned as a code instruction's are, as if
  /// written at the use, but kept apart from the stage's: part of the step.
  mutating func plannedHandlerAnswer(
    _ answered: [JSONValue], keyword: String, provider: Provider, name: String = "",
    registration: Registration,
    handler: PlannedHandler, values: inout CodeUseValues, useName: String,
    at location: SourceLocation
  ) async -> [PlannedStatement]? {
    let definition = Definition(
      name: "", node: registration.node, file: registration.file, names: scope.names,
      params: registration.params)
    let saved = (steps, signals, processes)
    let use = (flow.handlings, flow.resolvedBy, flow.rewrittenBy)
    defer { (flow.handlings, flow.resolvedBy, flow.rewrittenBy) = use }
    let problemsBefore = problems.count
    let outside = expansion
    steps = []
    expansion.uses.append(location)
    var made: [PlannedStatement] = []
    for (index, step) in answered.enumerated() {
      if step["execute"] != nil {
        if var planned = await executeStep(
          step, useName: useName, handler: handler, values: &values, definition: definition)
        {
          planned.keyword = keyword
          planned.execute?.name = name
          planned.execute?.provider = provider
          made.append(planned)
        }
      } else if let bound = codeStep(
        step, index: index, of: useName, definition: definition, asName: nil)
      {
        if flow.inLaunch {
          made += await launchNode(bound)
        } else {
          recorder.suspended += 1
          await planNode(bound)
          recorder.suspended -= 1
          made += steps
          steps = []
        }
      }
    }
    expansion = outside
    (steps, signals, processes) = saved
    return problems.count == problemsBefore ? made : nil
  }
}
