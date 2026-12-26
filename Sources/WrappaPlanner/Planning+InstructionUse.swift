import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A use of one of wrappa's own instructions, planned as a step.
extension Planning {
  mutating func planInstruction(_ instruction: any WrappaInstruction.Type, _ bound: BoundStatement)
    async
  {
    let stepsBefore = steps.count
    await planInstructionUse(instruction, bound)
    // A MOUNT or START that fails to plan is reported there, not again at its UNMOUNT or
    // STOP.
    if ["MOUNT", "START"].contains(instruction.signature.keyword), steps.count == stepsBefore,
      let name = bound.syntax.asName?.literal.flatMap(planName)
    {
      processes.failedHandles.insert(name)
    }
  }

  /// The instruction made from its use; nil when it can't be, with its problems reported
  /// where they were written.
  mutating func made(
    _ instruction: any WrappaInstruction.Type, _ planned: PlannedUse, at location: SourceLocation
  ) -> (any WrappaInstruction)? {
    do {
      return try instruction.make(planned.use)
    } catch {
      for problem in error.problems {
        let at =
          problem.option.map { planned.options[$0] }
          ?? problem.argument.flatMap {
            $0 < planned.arguments.count ? planned.arguments[$0] : nil
          } ?? location
        problems.append(Problem(check: problem.check, message: problem.message, location: at))
      }
      return nil
    }
  }

  private mutating func planInstructionUse(
    _ instruction: any WrappaInstruction.Type, _ bound: BoundStatement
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
      await addsFromStagePlanned(signature.keyword, bound, resolved: planned),
      let attached = await withMountUses(bound)
    else { return }
    let untyped = attached.filter { $0.typed == nil }
    planned.use.options += untyped.map(\.option)
    planned.options += untyped.map(\.at)
    guard
      let (typed, stageSources) = await planAllMounts(
        signature.keyword, bound, &planned, attached: attached)
    else { return }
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
      guard
        let outcome = await runCommandRunners(
          signature.keyword, bound, &planned, mounts: attached.map(\.option))
      else { return }
      handling = outcome.handling
      flow.rewrittenBy = outcome.rewrittenBy
      addRunOptions(&planned, at: node.location)
    }
    let use = planned.use
    guard let made = made(instruction, planned, at: node.location) else { return }
    // docs/wrapp/stores.md § "What a build may reach" - the stores a step reaches, each one
    // a build may reach; APP --store's, each one the app's program may find.
    guard let reached = storesReached(by: signature.keyword, use, at: node.location) else {
      return
    }
    if signature.keyword == "APP" { checkAppStores(use, at: node.location) }
    let context = PlanStepContext(
      request: request, access: access, folder: folder, at: node.location,
      handledDownloads: Set(flow.handlings.compactMap(\.url)), commandHandled: handling != nil,
      lookups: lookups)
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
    flow.handlings += typed.handlings
    var recorded = use
    for (option, _) in typed.options { recorded.options.append(option) }
    if let record = await context.app {
      merge(record, at: node.location)
      return
    }
    // One wrong is reported, and the step still planned, so what follows it isn't.
    signals.nextStepSignals =
      await stepSignals(
        signature.keyword, recorded, at: node.location, asName: node.asName?.literal)
      ?? []
    let with = await planWithListeners(bound)
    await recordStep(
      signature.keyword, use: recorded, node: node, context: context,
      mounts: (reached, stageSources), written: writtenLine(bound), with: with)
  }

  /// docs/wrapp/paths.md § "`stage://`" - a stage an `ADD` adds from is planned first,
  /// the step waiting for it: one written there, or one a registered scheme's path
  /// resolves to. False when it couldn't be, which was reported.
  private mutating func addsFromStagePlanned(
    _ keyword: String, _ bound: BoundStatement, written: Bool = false, resolved: PlannedUse? = nil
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
    _ keyword: String, _ bound: BoundStatement, _ planned: inout PlannedUse,
    mounts: [InstructionUse.GivenOption]
  ) async -> RunnerOutcome? {
    guard let index = planned.use.arguments.indices.last,
      let command = Self.buildCommand(planned.use.arguments[index]),
      var given = runnerOptions(bound, declared: planned.use.options.map(\.value))
    else { return nil }
    given += mounts.map { mount in
      RunnerOption(
        name: mount.name, sent: mount.value, value: .value(mount.value ?? .null),
        location: bound.syntax.location, wrappas: true)
    }
    guard
      let outcome = await planRunners(
        keyword, command: command, given: given, asName: bound.syntax.asName?.literal,
        hearsProcess: Self.hearsItsProcess(bound), at: bound.syntax.location)
    else { return nil }
    if outcome.handling == nil, let raw = bound.syntax.raw,
      !(await checkLaterLines(raw, keyword: keyword))
    {
      return nil
    }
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
    _ bound: BoundStatement, _ planned: inout PlannedUse, stageSources: [String: String]
  ) async -> Bool {
    let node = bound.syntax
    guard let edited = await editorHandling(bound, &planned) else { return false }
    guard let edited else { return true }
    guard let reached = storesReached(by: "EDIT", planned.use, at: node.location) else {
      return true
    }
    let context = PlanStepContext(
      request: request, access: access, folder: folder, at: node.location,
      handledDownloads: [], commandHandled: false, lookups: lookups)
    flow.handlings.append(edited)
    signals.nextStepSignals = await stepSignals("EDIT", planned.use, at: node.location) ?? []
    await recordStep(
      "EDIT", use: planned.use, node: node, context: context, mounts: (reached, stageSources))
    return true
  }

  /// A step's mounts of registered types, planned, and taken out of its use, so only
  /// wrappa's own are its instruction's: their handlings, and the options taken out, put
  /// back when the step is recorded. Nil when one fails, which is reported.
  private mutating func separateTypeMounts(
    _ keyword: String, _ bound: BoundStatement, _ planned: inout PlannedUse,
    attached: [WithMount]
  ) async -> (
    handlings: [PlannedHandling], options: [(InstructionUse.GivenOption, SourceLocation)]
  )? {
    guard ["RUN", "MOUNT"].contains(keyword) else { return ([], []) }
    guard let found = await planTypeMounts(keyword, bound) else { return nil }
    let ofWith = attached.compactMap(\.typed)
    var taken = attached.filter { $0.typed != nil }.map { ($0.option, $0.at) }
    guard keyword == "RUN", !found.isEmpty else {
      return (found.map(\.handling) + ofWith, taken)
    }
    let indexes = Set(found.map(\.index))
    var kept: [InstructionUse.GivenOption] = []
    var keptAt: [SourceLocation] = []
    var mount = 0
    for (option, location) in zip(planned.use.options, planned.options) {
      if option.name == "mount" {
        defer { mount += 1 }
        if indexes.contains(mount) {
          taken.append((option, location))
          continue
        }
      }
      kept.append(option)
      keptAt.append(location)
    }
    planned.use.options = kept
    planned.options = keptAt
    return (found.map(\.handling) + ofWith, taken)
  }

  /// A `MOUNT` of a registered type: a node of its own, its place and remove steps under
  /// its `handled-by`, in place until its `UNMOUNT`.
  private mutating func recordTypeMount(
    _ bound: BoundStatement, _ planned: PlannedUse, _ mount: PlannedHandling
  ) async {
    let node = bound.syntax
    guard checkMountsCollide([mount.writes], at: node.location) else { return }
    let context = PlanStepContext(
      request: request, access: access, folder: folder, at: node.location,
      handledDownloads: [], commandHandled: false, lookups: lookups)
    flow.handlings.append(mount)
    await recordStep("MOUNT", use: planned.use, node: node, context: context)
  }

  /// A step's mounts: those of registered types planned and taken out of its use, then
  /// wrappa's own, and none colliding. Nil when that fails, which is reported, or when
  /// it's a `MOUNT` of a registered type, recorded here.
  private mutating func planAllMounts(
    _ keyword: String, _ bound: BoundStatement, _ planned: inout PlannedUse,
    attached: [WithMount]
  ) async -> (
    typed: (handlings: [PlannedHandling], options: [(InstructionUse.GivenOption, SourceLocation)]),
    stageSources: [String: String]
  )? {
    // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a mount of a registered
    // type is its type's place and remove steps: around the step, or a MOUNT's own.
    guard let typed = await separateTypeMounts(keyword, bound, &planned, attached: attached)
    else { return nil }
    if keyword == "MOUNT", let mount = typed.handlings.first {
      await recordTypeMount(bound, planned, mount)
      return nil
    }
    guard let stageSources = await planMounts(keyword, &planned, node: bound.syntax),
      checkMountsCollide(
        typed.handlings.map(\.writes) + mountSpecs(keyword, planned.use).map(Self.ownWrites),
        at: bound.syntax.location)
    else { return nil }
    return (typed, stageSources)
  }
}
