import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit

/// How a runner's `START`ed process is asked to stop in a build: its `stop`, sent to a
/// fresh process of its handler, under its work's sandbox, which may signal the process it
/// stops, being in another sandbox; answered once the process has ended.
/// - docs/extensions/extension-protocol.md § "Stopping a started process"
struct RunnerStop: Sendable {
  var implementation: HandlerImplementation
  var tree: URL
  var temporary: URL
  /// Where each `stop`'s marker and control files go, a folder of its own made in it.
  var containment: URL
  var helloTimeLimit: Duration
  var output: @Sendable (WrappaExecutor.OutputStream, String) -> Void
  var onWarning: @Sendable (String) -> Void

  func ask(
    input: JSONValue, pid: pid_t,
    under made: (sandbox: SandboxProfile, environment: [String: String])
  ) async throws {
    // It may signal any process, as SBPL can't say which (docs/isolation.md), but what it
    // starts is contained, and ended once it has answered, as a step's is.
    let container = try Container(
      folder: containment.appending(path: "stop-\(UUID().uuidString)", directoryHint: .isDirectory))
    var sandbox = made.sandbox
    sandbox.containerRules = "(allow signal)\n" + container.profileRules
    let onWarning = self.onWarning
    func endWhatItStarted() async {
      let left = await container.kill()
      if !left.isEmpty { onWarning(Container.leftMessage(left, of: "the command runner's stop")) }
      container.remove()
    }
    var request = ExecuteRequest(
      name: "", phase: .build, input: input, tree: tree, temp: temporary, granted: [:])
    request.provider = .commandRunner
    request.action = "stop"
    request.sent = ["input": input, "pid": .number(Double(pid))]
    let responder = ExecuteResponder(
      rules: ExecuteRules(
        calls: [], downloads: [], unlistedDownloads: false, signals: [:], process: false,
        ready: false),
      named: "the command runner's stop", runCall: { _ in ["ok": false] },
      fetch: { _, _, _, _ in throw ExecuteFailed("a stop downloads nothing") },
      trigger: { _, _ in })
    do {
      try await ExecuteWork.run(
        implementation, request: request, sandbox: sandbox, environment: made.environment,
        responder: responder, output: output, helloTimeLimit: helloTimeLimit)
    } catch {
      await endWhatItStarted()
      throw error
    }
    await endWhatItStarted()
  }
}
