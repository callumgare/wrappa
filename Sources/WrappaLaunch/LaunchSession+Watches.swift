import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A registered watchable's watch in a launch: the app's copy of its program, unsandboxed,
// sent `watch` in the `launch` phase as its signal is armed, its output in the launch's
// log, and `unwatch` once it's disarmed.
// - docs/extensions/extension-points.md § "REGISTER WATCHABLE"
// - docs/extensions/extension-protocol.md § "Watching"
extension LaunchSession {
  /// The watch of a watcher the plan recorded with its `handler`.
  func watchProbe(
    _ watcher: JSONValue, params: [String: MonitoredProcess], step: Int?, at node: LaunchNode
  ) throws(LaunchFailure) -> any WatcherProbe {
    guard let program = watcher["handler"]?["program"]?.stringValue else {
      throw failure(node, "its watcher's handler isn't in the app")
    }
    var scope = self.scope
    scope.params = params
    var arguments: [JSONValue] = []
    for tagged in watcher["arguments"]?.arrayValue ?? [] {
      // docs/extensions/extension-protocol.md § "Watching" - worked out as the signal is
      // armed, so every one is known.
      do throws(ValueProblem) {
        arguments.append(try scope.evaluate(tagged, at: node.at))
      } catch {
        throw failure(node, error.message)
      }
    }
    // docs/extensions/extension-protocol.md § "Watching" - its `path` left out while its
    // program isn't known.
    let process = params.values.first.map { given -> JSONValue in
      var sent: [String: JSONValue] = ["pid": .number(Double(given.pid))]
      if !given.path.isEmpty { sent["path"] = .string(given.path) }
      return .object(sent)
    }
    let executable = settings.app.contents.appending(path: program)
    let name = watcher["name"]?.stringValue ?? watcher["watchable"]?.stringValue ?? ""
    let log = self.log
    let named = "the watchable \(watcher["watchable"]?.stringValue ?? name)"
    let at = node.at
    let watch = HandlerWatch(
      WatchStart(
        implementation: .executable(executable), name: name, phase: .launch,
        arguments: arguments,
        context: watcher["context"] ?? ["used-in": "launch", "stage": .null],
        process: process, fields: watcher["fields"] ?? ["type": "object"], sandbox: nil,
        environment: settings.environment,
        temporaryRoot: sessionFolder?.folder ?? settings.roots.temporary,
        helloLimit: .seconds(10), unwatchLimit: .seconds(60),
        output: { line in log?.line("\(named): \(line)") },
        warn: { message in log?.line("warning: \(message)") },
        failed: { message in
          Task { await self.watchFailed(message, step: step, at: at) }
        }))
    handlerWatches.append(watch)
    log?.line("\(node.named): \(named) is watching")
    watch.begin()
    return HandlerWatchProbe(watch)
  }

  /// docs/extensions/extension-protocol.md § "Watching" - a watch that fails while the
  /// step that armed its signal runs fails that step, which a `TRY` can catch: it's ended,
  /// as its `--fail-when` would end it, and fails naming why. Once that step has finished
  /// (or for a signal no step armed), it fails the launch.
  func watchFailed(_ message: String, step: Int?, at: PlanLocation) {
    if let step, signals.watchFailures[step] == nil {
      if runnerSteps[step] != nil || running[step] != nil {
        signals.watchFailures[step] = message
        endRunningStep(step)
        return
      }
      if let id = signals.readyWaits[step] {
        signals.watchFailures[step] = message
        cancelWait(id)
        return
      }
    }
    failLaunch(LaunchFailure(message, step: at))
  }

  /// Each watch's end, once the launch is done with them: `unwatch` sent, if it wasn't,
  /// and each waited for.
  func endWatches() async {
    let watches = handlerWatches
    handlerWatches = []
    for watch in watches {
      watch.unwatch()
      await watch.ended()
    }
  }
}
