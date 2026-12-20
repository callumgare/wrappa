import Foundation
import WrappaSyntax

extension Planning {
  /// The stage `--target` names, or nil for the default build; a name that's no stage, or
  /// a default build with no top-level steps, is a problem.
  mutating func resolvedTarget() -> StageKey? {
    var target: StageKey?
    if let name = request.target {
      target = graph.target(name)
      if target == nil {
        problems.append(
          Problem(
            check: "unknown-target",
            message: "--target \(name) names no stage: "
              + (graph.order.isEmpty
                ? "the .wap file has none"
                : "there are "
                  + graph.order.map { graph.stages[$0]!.display }.joined(separator: ", ")),
            location: nil))
      }
    } else if !Self.buildsSomething(program.files[0].bound.nodes) {
      // docs/wrapp/blocks-and-scope.md § "The top level" - a file whose top level has no
      // step can't be built without a --target, unless it has no stage and a LAUNCH.
      problems.append(
        Problem(
          check: "nothing-to-build",
          message: "the top level has no steps to build: give a --target, one of its stages, "
            + "or build on one with FROM",
          location: nil))
    }
    return target
  }
}
