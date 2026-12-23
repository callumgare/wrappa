import WrappaExtensionKit
import WrappaSyntax

// `ON BUILD END`: registered where it's reached, inherited through `FROM`, planned at the
// build's end, last-registered first (docs/wrapp/instructions/on.md § "`ON BUILD END`").
extension Planning {
  mutating func recordEndBlock(_ node: BoundStatement) {
    endBlocks.append(
      EndBlock(
        node: node, context: signalContext, stage: stageDisplay,
        id: declID(node.syntax.location),
        topLevel: (atTopLevel && expansion.via.isEmpty) || topFrom.restrictAll))
  }

  /// What a stage starts with: the top level's end blocks, with a target, as a top-level
  /// one is every stage's; and nothing armed of its own.
  mutating func startStageSignals(_ key: StageKey) {
    armings = []
    endBlocks = key.file == 0 && request.target != nil ? signals.topEndBlocks : []
  }

  /// What a stage built `FROM` another starts with: its end blocks, and its watchers armed
  /// again, in this stage's tree.
  mutating func inheritSignals(_ parent: StageResult) {
    endBlocks = parent.endBlocks
    armings = []
    for arming in parent.armings { arm(arming) }
  }

  /// The end steps: each block's steps, last-registered first, the run order carrying on
  /// through them (docs/wrapp/states-and-signals.md § "The run order" - the end
  /// steps come last). Every `ON` has stopped listening by then, at its own stage's end.
  mutating func planBuildEnd(_ blocks: [EndBlock]) async -> [PlannedStatement] {
    endListeners(of: nil, all: true)
    var planned: [PlannedStatement] = []
    let outside = place
    for (index, block) in blocks.reversed().enumerated() {
      scope.names = block.context.names
      scope.params = block.context.params
      scope.file = block.context.file
      expansion = block.context.expansion
      steps = []
      processes = AliveState()
      hasTree = true
      // docs/building/planning.md § "Its schema" - build-end: an end step's run has the
      // stage whose ON BUILD END registered it.
      recorder.endStage = .some(block.stage)
      // docs/wrapp/instructions/from.md § "FROM" - a top-level one's steps are a target's end
      // steps too, so they use nothing only FROM gives.
      await restrictingThroughFrom(block.topLevel) { await $0.planNodes(block.node.body ?? []) }
      for var step in steps {
        step.end = EndPlace(stage: block.stage, body: index)
        planned.append(step)
      }
    }
    recorder.endStage = nil
    let names = scope.names
    enter(outside)
    scope.names = names
    return planned
  }

  /// The plan's signals, in the order first declared: a `MANUAL TRIGGER` signal's
  /// lasting triggers, in the run order; a watcher's, known only as the build runs, null.
  var plannedSignals: [PlannedSignal] {
    signals.order.compactMap { key in
      guard let decl = signals.decls[key] else { return nil }
      return PlannedSignal(
        name: decl.name, schema: decl.schema,
        triggers: decl.watcher == nil && !decl.byCode ? signals.lasting[key] ?? [] : nil, key: key,
        watcher: decl.planned, fieldKinds: decl.fieldKinds, fieldDefaults: decl.fieldDefaults)
    }
  }
}
