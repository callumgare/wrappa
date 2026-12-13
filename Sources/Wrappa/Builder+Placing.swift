import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// What a build places in the app beside its tree: the launcher, the handlers a launch
// uses, and the launch itself.
extension Builder {
  /// wrappa's launcher, written fresh by every build
  /// (docs/wrapp/instructions.md § "APP" - without `--executable`).
  func placeLauncher(in contents: URL, tree: AppTree) throws {
    let launcher = try LauncherResource.locate(override: wrappa.configuration.resourceFolder)
    let target = contents.appending(path: "MacOS/\(Self.launcherName)")
    try place(launcher, at: target, tree: tree)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: try tree.placeable(target).path(percentEncoded: false))
  }

  /// Each handler a launch uses, copied into the app once, by the SHA-256 of the one file
  /// that runs, keeping its name, mode 755, where the launch's `handler` names it
  /// (docs/extensions/executable-handlers.md § "In a launch").
  func placeHandlers(in contents: URL, tree: AppTree) throws {
    guard case .steps(let steps, _)? = plan.launch?.form else { return }
    var handlers: [String: PlannedHandler] = [:]
    func collect(_ steps: [PlannedStatement]) {
      for step in steps {
        // docs/extensions/executable-handlers.md § "In a launch" - a scheme's program that
        // downloads what a launch's work declared is in the app too.
        // A scheme's program that resolves a path only the launch knows is too.
        for handler in [step.handler] + step.handledBy.map(\.handler) + step.launchHandlers {
          if let handler, handler.implementation != nil, handler.core == nil {
            handlers[handler.program] = handler
          }
        }
        collect(
          (step.body ?? []) + (step.branches ?? []).flatMap(\.body) + (step.codeSteps ?? [])
            + (step.execute?.calls ?? []) + step.handledBy.flatMap(\.calls))
      }
    }
    // The signals declared outside the launch that it names: a registered watchable's
    // program they watch with is in the app too.
    collect(steps + (plan.launch?.signals ?? []))
    for (path, handler) in handlers.sorted(by: { $0.key < $1.key }) {
      let target = contents.appending(path: path)
      // A handler registered through a link: the file it points to, whose bytes were
      // hashed, never the link.
      try place(
        handler.implementation!.program.resolvingSymlinksInPath(), at: target, tree: tree)
      // The copy is what the launch runs: checked to be the file that was planned.
      do {
        try Self.checkUnchanged(try tree.placeable(target), sha256: handler.sha256)
      } catch let failed as ExecuteFailed {
        throw WrappaError(code: .stepFailed, summary: failed.description, step: nil)
      }
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: try tree.placeable(target).path(percentEncoded: false))
    }
  }

  /// The launch, as `Resources/wrappa/launch.json` (docs/building/planning.md § "Its schema").
  func writeLaunch(in contents: URL, tree: AppTree) throws {
    let folder = contents.appending(path: "Resources/wrappa", directoryHint: .isDirectory)
    try tree.makeFolder(folder)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let file = try tree.placeable(folder.appending(path: "launch.json"))
    if (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))) != nil
    {
      try tree.remove(file)
    }
    try encoder.encode(plan.launchJSON).write(to: file)
  }
}
