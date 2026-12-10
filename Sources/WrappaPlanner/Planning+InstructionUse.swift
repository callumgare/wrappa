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
    // A MOUNT that fails to plan is reported there, not again at its UNMOUNT.
    if instruction.signature.keyword == "MOUNT", steps.count == stepsBefore,
      let name = bound.syntax.asName?.literal
    {
      processes.failedMounts.insert(name)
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
    guard await addsFromStagePlanned(signature.keyword, bound, written: true),
      var planned = await use(of: bound),
      await addsFromStagePlanned(signature.keyword, bound, resolved: planned)
    else { return }
    guard let stageSources = await planMounts(signature.keyword, &planned, node: node) else {
      return
    }
    guard await planStageSources(signature.keyword, &planned) else { return }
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
      handledDownloads: Set(flow.handlings.compactMap(\.url)))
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
    if reportForeign(signature.keyword, planned.foreign) { return }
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
}
