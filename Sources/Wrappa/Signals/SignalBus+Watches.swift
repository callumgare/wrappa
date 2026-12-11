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
  /// What the build may read, and the search path programs are looked up on: a
  /// `program` its needs name is found as a `RUN`'s `--uses` is. What working out the
  /// access threw fails each watch as it's armed.
  var access: Result<Access, any Error>
  var searchPath: [String]
  var log: @Sendable (LogEntry.Level, String) -> Void
}

// A registered watchable's watch, as a build arms its signal: a fresh process of its
// handler, in the sandbox its needs make, sent `watch`, and `unwatch` once disarmed.
// - docs/extensions/extension-points.md § "REGISTER WATCHABLE"
// - docs/extensions/extension-protocol.md § "Watching"
extension SignalBus {
  func watchProbe(
    _ registered: RegisteredWatcher, at location: SourceLocation,
    params: [String: MonitoredProcess], step: Int?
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
    // - docs/extensions/executable-handlers.md § "Registering one" - the handler must be
    //   the file the build was planned with.
    // - docs/extensions/extension-protocol.md § "What it needs" - each path's checksum
    //   checked, and each program found, before it starts.
    let made: (sandbox: SandboxProfile, searchPath: [String])?
    do {
      try Builder.checkUnchanged(implementation.program, sha256: registered.handler.sha256)
      made = try Self.watchSandbox(
        registered.needs, implementation, access: try watching.access.get(),
        searchPath: watching.searchPath)
    } catch {
      watchFailed(
        "the watchable \(registered.name)'s watch: its handler couldn't start: \(error)",
        step: step)
      made = nil
    }
    let watch = HandlerWatch(
      WatchStart(
        implementation: implementation, name: registered.name, phase: .build,
        arguments: arguments, context: registered.context, process: process,
        fields: registered.fields, sandbox: made?.sandbox,
        environment: [
          "PATH": (implementation.pathFolders + (made?.searchPath ?? ProgramResolver.macOSFolders))
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .joined(separator: ":"),
          "LANG": "en_US.UTF-8",
        ], temporaryRoot: watching.temporaryRoot, helloLimit: watching.helloLimit,
        unwatchLimit: watching.unwatchLimit,
        output: { line in log(.info, "\(shown): \(line)") },
        warn: { message in log(.warning, message) },
        failed: { message in Task { await self.watchFailed(message, step: step) } }))
    // One that couldn't start has failed already: it's never begun.
    guard made != nil else { return HandlerWatchProbe(watch) }
    handlerWatches.append(watch)
    watch.begin()
    return HandlerWatchProbe(watch)
  }

  /// docs/extensions/extension-points.md § "REGISTER WATCHABLE" - in a build, its watch
  /// runs in the sandbox its needs make, and nothing else: its own implementation, the
  /// paths and programs its `fs-access` names, and the network only with
  /// `network-access`. Each path with a checksum is checked against it, and each program
  /// found as a `RUN`'s `--uses` is, its folder on the `PATH`
  /// (docs/extensions/extension-protocol.md § "What it needs").
  static func watchSandbox(
    _ needs: JSONValue, _ implementation: HandlerImplementation, access: Access,
    searchPath: [String]
  ) throws -> (sandbox: SandboxProfile, searchPath: [String]) {
    var paths: [URL] = []
    var links: [URL] = []
    var programs: [ResolvedProgram] = []
    let resolver = ProgramResolver(searchPath: searchPath, access: access)
    for item in needs["fs-access"]?.arrayValue ?? [] {
      if let path = item["path"]?.stringValue {
        let url = URL(fileURLWithPath: path)
        if let checksum = item["checksum"]?.stringValue {
          do {
            try FileChecksum.verify(url, matches: checksum)
          } catch {
            throw Refusal("its needed \(path): \(error)")
          }
        }
        paths.append(url)
      }
      if let program = item["program"]?.stringValue {
        let found: ResolvedProgram?
        do {
          found = try resolver.resolve(program)
        } catch {
          throw Refusal("its needed program \(program): \(error.message)")
        }
        guard let found else { continue }
        programs.append(found)
        let allowed = found.allowed
        paths += allowed.paths.map { URL(fileURLWithPath: $0) }
        links += allowed.exact.map { URL(fileURLWithPath: $0) }
      }
    }
    let network = !(needs["network-access"]?.arrayValue ?? []).isEmpty
    return (
      SandboxProfile(
        readWrite: [], readOnly: implementation.own + paths, network: network,
        exact: implementation.exact + links),
      resolver.stepSearchPath(programs: programs)
    )
  }

  /// docs/extensions/extension-protocol.md § "Watching" - a watch that fails while the
  /// step that armed its signal runs fails that step; once that step has finished (or for
  /// a signal no step armed), it fails the build, naming no step.
  func watchFailed(_ message: String, step: Int?) {
    let armedByStepRunning = step != nil && step == stepRunning
    fail(SignalFailure(message: message, ofTheBuild: !armedByStepRunning))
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
