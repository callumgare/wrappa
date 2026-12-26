import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// Stopping a started process a command runner runs
/// (docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER").
extension LaunchSession {
  /// The runner's `stop`, sent to a fresh process of the app's copy of its handler, in the
  /// `launch` phase; answered once the process has ended.
  static func askStop(
    _ executable: HandlerImplementation, input: JSONValue, pid: pid_t, temp: URL,
    environment: [String: String], log: LaunchLog?, helloLimit: Duration
  ) async throws {
    let folder = temp.appending(path: "stop-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var request = ExecuteRequest(
      name: "", phase: .launch, input: input, tree: folder, temp: folder, granted: [:])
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
    try await ExecuteWork.run(
      executable, request: request, sandbox: nil, environment: environment,
      responder: responder, output: { _, line in log?.line("stop: \(line)") },
      helloTimeLimit: helloLimit)
  }

  /// Stops a started process a runner runs: the runner's `stop` first, then `SIGTERM`
  /// and `SIGKILL` for what's left of its step; it ends once that has.
  func stopRunner(_ entry: AliveProcess, _ runner: RunnerProcess) async {
    log?.line("stopping \(entry.name ?? "the process") (pid \(entry.pid))")
    await runner.stop()
    LaunchProcesses.signal(processes.members(step: entry.step), SIGTERM)
    let (grace, step, processes) = (settings.quitGrace, entry.step, self.processes)
    let killer = Task {
      do { try await Task.sleep(for: .seconds(grace)) } catch { return }
      LaunchProcesses.signal(processes.members(step: step), SIGKILL)
    }
    await waitForWhatItStarted(started: [], step: entry.step)
    killer.cancel()
    processEnded(entry.pid)
  }
}
