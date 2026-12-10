import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A use of one of wrappa's own instructions, planned as a step.
extension Planning {
  mutating func planInstruction(_ instruction: any WrappaInstruction.Type, _ bound: BoundNode)
    async
  {
    let stepsBefore = steps.count
    await planInstructionUse(instruction, bound)
    // A MOUNT or START that fails to plan is reported there, not again at its UNMOUNT or
    // STOP.
    if ["MOUNT", "START"].contains(instruction.signature.keyword), steps.count == stepsBefore,
      let name = bound.syntax.asName?.literal
    {
      processes.failedHandles.insert(name)
    }
  }

  private mutating func planInstructionUse(
    _ instruction: any WrappaInstruction.Type, _ bound: BoundNode
  )
    async
  {
    let node = bound.syntax
    let signature = instruction.signature
    flow.handlings = []
    flow.resolvedBy = []
    flow.rewrittenBy = []
    guard await addsFromStagePlanned(signature.keyword, bound, written: true),
      var planned = await use(of: bound),
      await addsFromStagePlanned(signature.keyword, bound, resolved: planned)
    else { return }
    guard let stageSources = await planMounts(signature.keyword, &planned, node: node) else {
      return
    }
    guard await planStageSources(signature.keyword, &planned) else { return }
    // docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER" - every RUN's and
    // START's command is asked about, and its options RUN doesn't have are its runner's.
    var handling: PlannedHandling?
    // docs/extensions/extension-points.md § "REGISTER EDITOR" - an EDIT of a registered
    // editor's options is its editor's steps, part of the step.
    if signature.keyword == "EDIT",
      await planEdited(bound, &planned, stageSources: stageSources)
    {
      return
    }
    if ["RUN", "START"].contains(signature.keyword) {
      guard let outcome = await runCommandRunners(signature.keyword, bound, &planned) else {
        return
      }
      handling = outcome.handling
      flow.rewrittenBy = outcome.rewrittenBy
      addRunOptions(&planned, at: node.location)
    }
    let (use, optionLocations, argumentLocations) = (
      planned.use, planned.options, planned.arguments
    )
    let made: any WrappaInstruction
    do {
      made = try instruction.make(use)
    } catch {
      for problem in error.problems {
        let location =
          problem.option.map { optionLocations[$0] }
          ?? problem.argument.flatMap {
            $0 < argumentLocations.count ? argumentLocations[$0] : nil
          } ?? node.location
        problems.append(Problem(check: problem.check, message: problem.message, location: location))
      }
      return
    }
    // docs/wrappfile/stores.md § "Stores" - the stores a step reaches, each one a build
    // may reach; APP --store's, each one the app's program may find.
    guard let reached = storesReached(by: signature.keyword, use, at: node.location) else {
      return
    }
    if signature.keyword == "APP" { checkAppStores(use, at: node.location) }
    let context = PlanStepContext(
      request: request, access: access, folder: folder, at: node.location,
      handledDownloads: Set(flow.handlings.compactMap(\.url)), commandHandled: handling != nil)
    do {
      try await made.body(context)
    } catch let problem as Problem {
      problems.append(problem)
      return
    } catch {
      problems.append(
        Problem(
          check: "refused", message: "\(signature.keyword): \(error)", location: node.location))
      return
    }
    if let handling { flow.handlings.append(handling) }
    if handling == nil, reportForeign(signature.keyword, planned.foreign) { return }
    if let record = await context.app {
      merge(record)
      return
    }
    // One wrong is reported, and the step still planned, so what follows it isn't.
    signals.nextStepSignals = await stepSignals(signature.keyword, use, at: node.location) ?? []
    await recordStep(
      signature.keyword, use: use, node: node, context: context,
      mounts: (reached, stageSources))
  }

  /// docs/wrappfile/paths.md § "`stage://`" - a stage an `ADD` adds from is planned first,
  /// the step waiting for it: one written there, or one a registered scheme's path
  /// resolves to. False when it couldn't be, which was reported.
  private mutating func addsFromStagePlanned(
    _ keyword: String, _ bound: BoundNode, written: Bool = false, resolved: PlannedUse? = nil
  ) async -> Bool {
    guard keyword == "ADD" else { return true }
    if written {
      guard let source = bound.arguments.first,
        case .literal(.string(let path)) = source.value, StagePath.split(path) != nil
      else { return true }
      return await stageSource(path, at: source.location) != nil
    }
    guard case .string(let path)? = resolved?.use.arguments.first, StagePath.split(path) != nil,
      !(bound.arguments.first.map {
        if case .literal(.string(path)) = $0.value { true } else { false }
      } ?? false)
    else { return true }
    return await stageSource(path, at: bound.syntax.location) != nil
  }

  /// A `RUN`'s or `START`'s command asked about: rewritten in its argument, and the steps
  /// of a runner that runs it itself. Nil when that fails, which is reported.
  private mutating func runCommandRunners(
    _ keyword: String, _ bound: BoundNode, _ planned: inout PlannedUse
  ) async -> RunnerOutcome? {
    guard let index = planned.use.arguments.indices.last,
      let command = Self.buildCommand(planned.use.arguments[index]),
      let given = runnerOptions(bound, declared: planned.use.options.map(\.value))
    else { return nil }
    guard
      let outcome = await planRunners(
        keyword, command: command, given: given, asName: bound.syntax.asName?.literal,
        at: bound.syntax.location)
    else { return nil }
    if !outcome.rewrittenBy.isEmpty { planned.use.arguments[index] = outcome.command.json }
    return outcome
  }

  /// In a block runner's steps, the `RUN`'s `--uses` and `--network`, added to each `RUN`'s
  /// and `START`'s own: a `--uses` beside its own, a `--network` where it gives none
  /// (docs/extensions/extension-points.md § "Its forms").
  private func addRunOptions(_ planned: inout PlannedUse, at location: SourceLocation) {
    for option in flow.runOptionsAdded {
      let given = planned.use.options.contains {
        $0.name == option.name && (option.name == "network" || $0.value == option.value)
      }
      if given { continue }
      planned.use.options.append(option)
      planned.options.append(location)
    }
  }

  /// An `EDIT` of a registered editor's options, planned as its editor's steps: true when
  /// it was one, planned or reported.
  private mutating func planEdited(
    _ bound: BoundNode, _ planned: inout PlannedUse, stageSources: [String: String]
  ) async -> Bool {
    let node = bound.syntax
    guard let edited = await editorHandling(bound, &planned) else { return false }
    guard let edited else { return true }
    guard let reached = storesReached(by: "EDIT", planned.use, at: node.location) else {
      return true
    }
    let context = PlanStepContext(
      request: request, access: access, folder: folder, at: node.location,
      handledDownloads: [], commandHandled: false)
    flow.handlings.append(edited)
    signals.nextStepSignals = await stepSignals("EDIT", planned.use, at: node.location) ?? []
    await recordStep(
      "EDIT", use: planned.use, node: node, context: context, mounts: (reached, stageSources))
    return true
  }
}
