import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

/// What a build's registered watchables' watches are started with: their time limits,
/// where their temporary folders go, and the `handlers` log their output and warnings go
/// to (docs/extensions/extension-protocol.md § "Watching" - its standard output and error
/// while it watches go to the `handlers` log in a build).
struct BusWatching: Sendable {
  var helloLimit: Duration
  var unwatchLimit: Duration
  var temporaryRoot: URL
  var log: @Sendable (LogEntry.Level, String) -> Void
}

// A registered watchable's watch, as a build arms its signal: a fresh process of its
// handler, in the sandbox its needs make, sent `watch`, and `unwatch` once disarmed.
// - docs/extensions/extension-points.md § "REGISTER WATCHABLE"
// - docs/extensions/extension-protocol.md § "Watching"
extension SignalBus {
  func watchProbe(
    _ registered: RegisteredWatcher, at location: SourceLocation,
    params: [String: MonitoredProcess]
  ) throws(Problem) -> any WatcherProbe {
    guard let implementation = registered.handler.implementation, let watching else {
      throw Problem(
        check: "handler-unusable", message: "\(registered.written)'s handler wasn't read",
        location: location)
    }
    var arguments: [JSONValue] = []
    for tagged in registered.arguments {
      if let known = tagged["value"] {
        arguments.append(known)
        continue
      }
      // docs/extensions/extension-protocol.md § "Watching" - worked out as it's armed.
      arguments.append(
        try ReachedValues.evaluate(tagged["expression"] ?? .null, at: location) { name in
          self.resolve(name, params: params, states: [:], data: nil)
        })
    }
    // docs/extensions/extension-protocol.md § "Watching" - a signal given a process sends
    // it as `process`, its `path` left out while its program isn't known.
    let process = params.values.first.map { given -> JSONValue in
      var sent: [String: JSONValue] = ["pid": .number(Double(given.pid))]
      if !given.path.isEmpty { sent["path"] = .string(given.path) }
      return .object(sent)
    }
    let shown = implementation.shown
    let log = watching.log
    let watch = HandlerWatch(
      WatchStart(
        implementation: implementation, name: registered.name, phase: .build,
        arguments: arguments, context: registered.context, process: process,
        fields: registered.fields, sandbox: Self.watchSandbox(registered.needs, implementation),
        environment: [
          "PATH": (implementation.pathFolders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
            .joined(separator: ":"),
          "LANG": "en_US.UTF-8",
        ], temporaryRoot: watching.temporaryRoot, helloLimit: watching.helloLimit,
        unwatchLimit: watching.unwatchLimit,
        output: { line in log(.info, "\(shown): \(line)") },
        warn: { message in log(.warning, message) },
        failed: { message in Task { await self.fail(SignalFailure(message: message)) } }))
    handlerWatches.append(watch)
    watch.begin()
    return HandlerWatchProbe(watch)
  }

  /// docs/extensions/extension-points.md § "REGISTER WATCHABLE" - in a build, its watch
  /// runs in the sandbox its needs make, and nothing else: its own implementation, the
  /// paths its `fs-access` names, and the network only with `network-access`.
  static func watchSandbox(_ needs: JSONValue, _ implementation: HandlerImplementation)
    -> SandboxProfile
  {
    let paths = (needs["fs-access"]?.arrayValue ?? []).compactMap { item -> URL? in
      item["path"]?.stringValue.map { URL(fileURLWithPath: $0) }
    }
    let network = !(needs["network-access"]?.arrayValue ?? []).isEmpty
    return SandboxProfile(
      readWrite: [], readOnly: implementation.own + paths, network: network,
      exact: implementation.exact)
  }

  /// Each watch's end, once the build is done with them: what's armed is disarmed, its
  /// `unwatch` sent, and each waited for.
  func endWatches() async {
    let watches = handlerWatches
    handlerWatches = []
    for watch in watches {
      watch.unwatch()
      await watch.ended()
    }
  }
}
