import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

extension Planning {
  /// docs/extensions/executable-handlers.md § "As a process" - one execute step marked as
  /// the process, or the plan fails.
  mutating func checkProcessStep(
    values: CodeUseValues, executes: [PlannedExecute], useName: String, at: SourceLocation
  ) {
    guard values.process && (executes.count != 1 || !executes[0].process) else { return }
    problems.append(
      Problem(
        check: "not-one-process-step",
        message:
          "\(useName) is run as a process, which its WITH or its --monitor-process needs, so it answers with one "
          + "execute step marked as the process: it answered with \(executes.count) execute "
          + "step\(executes.count == 1 ? "" : "s"), \(executes.count { $0.process }) marked",
        location: at))
  }

  /// docs/formats/plan.md § "A launch's nodes" - a use with an execute step is a node of
  /// its own, naming its program, its steps under it: returned in a launch, and in a
  /// build put in place of the steps the use added from `before` on.
  mutating func codeUseNode(
    _ useName: String, values: CodeUseValues, handler: PlannedHandler, at: SourceLocation,
    launchSteps: [PlannedStatement], from before: Int
  ) -> [PlannedStatement] {
    var use = PlannedStatement(
      keyword: useName, options: values.shownOptions, arguments: values.shownArguments, at: at,
      via: expansion.via)
    use.handler = handler
    if flow.inLaunch {
      use.codeSteps = launchSteps
      return [use]
    }
    use.run = recorder.current
    use.codeSteps = Array(steps[before...])
    steps.removeSubrange(before...)
    steps.append(use)
    return []
  }

  /// A use's handler as the plan names it, the app's copy, by the file that runs' SHA-256.
  /// docs/extensions/executable-handlers.md § "In a launch"
  static func plannedHandler(_ implementation: HandlerImplementation) -> PlannedHandler {
    // docs/formats/plan.md § "A step's run" - a core module's handlers are named by
    // module, folder and revision.
    if let core = implementation.core {
      return PlannedHandler(
        core: PlannedHandler.Core(module: core.module, path: core.path, revision: core.revision),
        implementation: implementation)
    }
    let runs = programHex(implementation)
    return PlannedHandler(
      program: "Resources/wrappa/handlers/\(runs)/" + implementation.program.lastPathComponent,
      sha256: runs, implementation: implementation)
  }

  /// The hex of an implementation's SHA-256.
  static func hex(_ implementation: HandlerImplementation) -> String {
    (implementation.checksum ?? "").replacingOccurrences(of: "sha256:", with: "")
  }

  /// The hex of the SHA-256 of the one file that runs: the registered file's own, or an
  /// artifact bundle's variant's.
  static func programHex(_ implementation: HandlerImplementation) -> String {
    let registered = URL(fileURLWithPath: implementation.shown)
    if registered.pathExtension != "artifactbundle",
      implementation.checksum != nil
    {
      return hex(implementation)
    }
    return (try? Checksum.ofSynchronously(implementation.program))?.sha256 ?? hex(implementation)
  }

  mutating func refuse(_ useName: String, _ message: String, at location: SourceLocation) {
    problems.append(
      Problem(check: "refused", message: "\(useName): \(message)", location: location))
  }
}
