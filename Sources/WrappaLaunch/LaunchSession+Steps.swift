import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaValues

/// A `LAUNCH` block run: its steps in order, each when the one before it ends, its
/// values worked out as they're reached (docs/app-runtime.md § "Launching" - a launch of
/// steps; docs/wrappfile/instructions.md § "The block form").
extension LaunchSession {
  /// What running nodes came to: on to the next, out of the innermost loop (`BREAK`), or
  /// the person quit, so nothing more runs.
  enum Flow: Sendable, Equatable {
    case next, breaking, quit
  }

  /// Runs a block's steps from the states the target had at the build's end, once the
  /// programs it's sure to use are found on this Mac, with the signals declared outside
  /// it that it names.
  func runSteps(_ steps: [JSONValue], states: [String: JSONValue], signals declared: [JSONValue])
    async throws(LaunchFailure) -> LaunchOutcome
  {
    self.states = states
    let nodes = steps.map(LaunchNode.init)
    try checkUnconditionalPrograms(nodes)
    let flow: Flow
    do throws(LaunchFailure) {
      for signal in declared { try declareSignal(LaunchNode(signal)) }
      startPolling()
      flow = try await run(nodes)
      // A failure beside the steps fails the launch, though the steps went on.
      if let sideFailure, quitSignal == nil { throw sideFailure }
    } catch {
      await endTheLaunch(failure: error)
      let error = sideFailure ?? error
      watching?.cancel()
      if quitSignal != nil { return LaunchOutcome(exitStatus: 0, failure: error, wasQuit: true) }
      // docs/app-runtime.md § "Launching" - one that fails after its window appeared is
      // logged and shows nothing.
      guard windowSeen else { throw error }
      log?.line("the launch failed: \(error.message)")
      return LaunchOutcome(exitStatus: error.exitCode ?? 1, failure: error)
    }
    await endTheLaunch(failure: nil)
    if let sideFailure, quitSignal == nil {
      watching?.cancel()
      guard windowSeen else { throw sideFailure }
      log?.line("the launch failed: \(sideFailure.message)")
      return LaunchOutcome(exitStatus: sideFailure.exitCode ?? 1, failure: sideFailure)
    }
    watching?.cancel()
    if flow == .quit || quitSignal != nil { return LaunchOutcome(exitStatus: 0, wasQuit: true) }
    log?.line("the launch's steps have all run")
    if windowSeen { return LaunchOutcome(exitStatus: 0) }
    // docs/app-runtime.md § "The loading and error windows" - for a launch that
    // succeeded, that the app ended before it opened a window.
    let report = LaunchFailure(
      "\(settings.app.name) ended before it opened a window: its launch's steps all ran")
    guard await ui.showError(report, log: log?.file) else {
      return quitBeforeTheErrorWindow(nil)
    }
    return LaunchOutcome(exitStatus: 0)
  }

  /// docs/app-runtime.md § "Before the first step" - each program a step reached whatever
  /// happens uses is looked for before the first runs; one that isn't on this Mac fails
  /// the launch, naming it.
  private func checkUnconditionalPrograms(_ nodes: [LaunchNode]) throws(LaunchFailure) {
    let finder = LaunchPrograms(contents: settings.app.contents, environment: settings.environment)
    let unconditional = LaunchPrograms.unconditional(nodes)
    for (program, step) in unconditional {
      do throws(LaunchFailure) {
        try finder.check(program)
      } catch {
        throw LaunchFailure(
          "\(error.message), and \(step.named) uses it, so the launch can't start",
          step: step.at)
      }
    }
    if !unconditional.isEmpty {
      let names = unconditional.map(\.program.name)
      log?.line(
        "found the programs the launch is sure to use: "
          + names.enumerated().filter { !names.prefix($0.offset).contains($0.element) }
          .map(\.element).joined(separator: ", "))
    }
  }

  /// Runs nodes in order, until one breaks out of a loop or the person quits.
  func run(_ nodes: [LaunchNode]) async throws(LaunchFailure) -> Flow {
    for node in nodes {
      if quitSignal != nil { return .quit }
      if let sideFailure { throw sideFailure }
      let flow = try await run(node)
      if flow != .next { return flow }
    }
    return quitSignal != nil ? .quit : .next
  }

  /// Runs one node. Each kind a launch's planner can't plan yet fails as one this
  /// launcher can't run.
  func run(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    if let flow = try await runByHandlers(node) { return flow }
    if try await runInPlace(node) { return .next }
    switch node.keyword {
    case "RUN": return try await runCommand(node)
    case "IF": return try await runIf(node)
    case "TRY": return try await runTry(node)
    case "WHILE", "REPEAT": return try await runLoop(node)
    case "FOR": return try await runFor(node)
    case "BREAK": return .breaking
    case "START": return try await start(node)
    case "STOP": return await stop(node)
    case "WAIT": return try await waitFor(node)
    case "UNMOUNT": return try await unmount(node)
    default:
      if Self.isCode(node) { return try await runCodeUse(node) }
      throw failure(node, "\(node.keyword) can't be run at launch by this launcher")
    }
  }

  /// Runs a node registered handlers do: a registered editor's `EDIT`, a `MOUNT` of a
  /// registered type or a `RUN` with one, a command runner's `RUN` or `START`; nil for
  /// any other.
  private func runByHandlers(_ node: LaunchNode) async throws(LaunchFailure) -> Flow? {
    if let handling = Self.editor(of: node) { return try await runEdited(node, by: handling) }
    if node.keyword == "MOUNT" { return try await mount(node) }
    if node.keyword == "RUN", !Self.typeMounts(of: node).isEmpty {
      return try await runMounted(node)
    }
    if let handling = Self.commandRunner(of: node) {
      return try await runHandled(node, by: handling)
    }
    return nil
  }

  /// Runs a node that's done as soon as it's reached, which the launch goes on from:
  /// false for any other.
  private func runInPlace(_ node: LaunchNode) async throws(LaunchFailure) -> Bool {
    switch node.keyword {
    case "CONST", "STATE", "SET": try declare(node)
    case "SIGNAL": try declareSignal(node)
    case "ON": try listen(node)
    case "TRIGGER": try trigger(node)
    case "EDIT": try await edit(node)
    default: return false
    }
    return true
  }

  /// docs/wrappfile/instructions.md § "IF" - the first branch whose condition holds, or
  /// the `ELSE`, decided when reached.
  private func runIf(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    for branch in node.branches {
      if let condition = branch.condition, try !holds(condition, at: node) { continue }
      return try await run(branch.body)
    }
    return .next
  }

  /// docs/wrappfile/instructions.md § "TRY" - a step that fails in its body skips the
  /// rest, and its `ELSE` runs reading the failure as `${error.…}`, or, with none, the
  /// failure is ignored. A quit isn't a failure: it never runs an `ELSE`. A `BREAK` in it
  /// leaves its loop.
  private func runTry(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let branches = node.branches
    do throws(LaunchFailure) {
      return try await run(branches.first?.body ?? [])
    } catch {
      if quitSignal != nil { return .quit }
      // A failure beside the steps isn't the body's: no TRY catches it.
      if let sideFailure { throw sideFailure }
      guard branches.count > 1 else {
        log?.line("\(node.named): a step failed, and is ignored: \(error.message)")
        return .next
      }
      log?.line("\(node.named): a step failed, so its ELSE runs: \(error.message)")
      scope.failures.append(error)
      defer { scope.failures.removeLast() }
      return try await run(branches[1].body)
    }
  }

  /// docs/wrappfile/instructions.md § "WHILE", § "REPEAT" - `WHILE` checks its condition
  /// before each pass, `REPEAT` its `UNTIL` after, so its body runs at least once; a
  /// `BREAK` leaves the loop.
  private func runLoop(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let repeating = node.keyword == "REPEAT"
    guard let condition = node.condition else { throw failure(node, "it has no condition") }
    while true {
      // A loop of steps that start nothing lets a quit in between its passes.
      await Task.yield()
      if quitSignal != nil { return .quit }
      if !repeating, try !holds(condition, at: node) { return .next }
      switch try await run(node.body) {
      case .quit: return .quit
      case .breaking: return .next
      case .next: break
      }
      if repeating, try holds(condition, at: node) { return .next }
    }
  }

  /// docs/wrappfile/instructions.md § "FOR" - once for each item of a list known when
  /// reached, the item read by its name until the `END`.
  private func runFor(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    guard let name = node.loopName, let tagged = node.list else {
      throw failure(node, "it has no name or list")
    }
    let list = try value(tagged, at: node)
    guard let items = list.arrayValue else {
      throw failure(
        node, "FOR goes through a list, not \(list.kindName.withArticle) \(list.jsonText)")
    }
    let before = scope.consts[name]
    defer { scope.consts[name] = before }
    for item in items {
      await Task.yield()
      if quitSignal != nil { return .quit }
      scope.consts[name] = item
      switch try await run(node.body) {
      case .quit: return .quit
      case .breaking: return .next
      case .next: continue
      }
    }
    return .next
  }

  /// docs/wrappfile/instructions.md § "CONST", § "STATE", § "SET" - its value worked out
  /// when reached, of its kind, or the step fails naming the value.
  private func declare(_ node: LaunchNode) throws(LaunchFailure) {
    guard let name = node.declaredName else { throw failure(node, "it names nothing") }
    guard let tagged = node.value else {
      // A state declared with no value has none until it's set.
      if node.keyword == "STATE" { scope.states[name] = nil }
      return
    }
    var value = try value(tagged, at: node)
    if let schema = node.schema, let problem = schema.problem(with: value) {
      throw failure(node, "\(node.keyword) \(name) = \(value.jsonText): \(problem)")
    }
    if let schema = node.schema {
      value = try givenPaths(
        value, tagged, schema: schema, at: node, naming: "\(node.keyword) \(name)")
    }
    // docs/wrappfile/types.md § "Kinds" - a field left out is its default.
    if let schema = node.schema { value = schema.filled(value) }
    if node.keyword == "CONST" {
      scope.consts[name] = value
    } else {
      let before = states[name]
      states[name] = value
      if node.keyword == "SET" { stateSet(name, from: before) }
    }
  }

  // MARK: Values

  /// A value given for a kind that holds a path, worked out when reached, with its paths
  /// written in full where it's given, as the planner writes one it knows: one of the Mac's
  /// from the folder the plan records with it, one in the app normalized, one with a
  /// scheme as written; through lists, maps and records, a kind a `REGISTER KIND`
  /// declares included. One in the app that isn't one fails the step naming the value.
  /// - docs/wrappfile/types.md § "Text with a meaning" - resolved where it's given
  /// - docs/building/planning.md § "Its schema" - `folder`, clarified 2026-12-11
  func givenPaths(
    _ value: JSONValue, _ tagged: JSONValue, schema: Schema, at node: LaunchNode, naming: String
  ) throws(LaunchFailure) -> JSONValue {
    guard let folder = tagged["folder"]?.stringValue else { return value }
    var wrong: String?
    let full = GivenPaths.full(value, schema: schema, folder: URL(fileURLWithPath: folder)) {
      wrong = wrong ?? $0
    }
    if let wrong { throw failure(node, "\(naming) = \(value.jsonText): \(wrong)") }
    return full
  }

  /// A value worked out where it's reached; one that can't be fails the step.
  func value(_ tagged: JSONValue, at node: LaunchNode) throws(LaunchFailure) -> JSONValue {
    do throws(ValueProblem) {
      return try scope.evaluate(tagged, at: node.at)
    } catch {
      throw failure(node, error.message)
    }
  }

  /// Whether a condition holds: it's true or false, or the step fails.
  func holds(_ tagged: JSONValue, at node: LaunchNode) throws(LaunchFailure) -> Bool {
    let value = try value(tagged, at: node)
    guard let holds = value.boolValue else {
      throw failure(
        node, "a condition is true or false, not \(value.kindName.withArticle) \(value.jsonText)")
    }
    return holds
  }

  /// A step's failure, naming it by its line, as the error window and the log name it,
  /// and as `${error.step}` reads it:
  /// - docs/app-runtime.md § "The loading and error windows"
  /// - docs/wrappfile/value-expressions.md § "The failure a `TRY` reads"
  func failure(_ node: LaunchNode, _ message: String, exitCode: Int32? = nil) -> LaunchFailure {
    LaunchFailure("\(node.named) failed: \(message)", step: node.at, exitCode: exitCode)
  }
}
