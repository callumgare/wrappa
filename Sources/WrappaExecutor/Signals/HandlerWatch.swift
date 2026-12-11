import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What a registered watchable's watch is started with, and told of what happens.
package struct WatchStart: Sendable {
  package var implementation: HandlerImplementation
  /// Its keyword as registered, in upper case, with no namespace.
  package var name: String
  package var phase: ProtocolPhase
  /// Its arguments, each worked out as the signal is armed.
  package var arguments: [JSONValue]
  /// `used-in`, `stage` and `folder`.
  package var context: JSONValue
  /// `{ "pid", "path" }`, for a signal given a process.
  package var process: JSONValue?
  /// Its data's fields, which each trigger's data is checked against.
  package var fields: JSONValue
  /// In a build, the sandbox its needs make; nil at launch.
  package var sandbox: SandboxProfile?
  package var environment: [String: String]
  package var temporaryRoot: URL
  package var helloLimit: Duration
  /// How long it has to answer `unwatch`: a minute.
  package var unwatchLimit: Duration
  /// Each line of its output.
  package var output: @Sendable (String) -> Void
  /// A warning, failing nothing: its `unwatch` unanswered in time.
  package var warn: @Sendable (String) -> Void
  /// What fails what armed its signal: a trigger whose data doesn't fit, a watch that
  /// ended by itself, or one that couldn't start.
  package var failed: @Sendable (String) -> Void

  package init(
    implementation: HandlerImplementation, name: String, phase: ProtocolPhase,
    arguments: [JSONValue], context: JSONValue, process: JSONValue?, fields: JSONValue,
    sandbox: SandboxProfile?, environment: [String: String], temporaryRoot: URL,
    helloLimit: Duration, unwatchLimit: Duration,
    output: @escaping @Sendable (String) -> Void, warn: @escaping @Sendable (String) -> Void,
    failed: @escaping @Sendable (String) -> Void
  ) {
    self.implementation = implementation
    self.name = name
    self.phase = phase
    self.arguments = arguments
    self.context = context
    self.process = process
    self.fields = fields
    self.sandbox = sandbox
    self.environment = environment
    self.temporaryRoot = temporaryRoot
    self.helloLimit = helloLimit
    self.unwatchLimit = unwatchLimit
    self.output = output
    self.warn = warn
    self.failed = failed
  }
}

/// A registered watchable's watch: a fresh process of its handler sent `watch` as its
/// signal is armed, each trigger it sends checked against its fields and kept until
/// they're read, and, once its signal is disarmed, sent `unwatch`
/// (docs/extensions/extension-protocol.md § "Watching").
package final class HandlerWatch: @unchecked Sendable {
  private let start: WatchStart
  private let lock = NSLock()
  private var triggers: [JSONValue] = []
  private var process: (any HandlerChannel)?
  private var watchID: String?
  private var unwatched = false
  private var unwatchSent = false
  private var watchEnded = false
  private var failedOnce = false
  private var watching: Task<Void, Never>?
  private var unwatching: Task<Void, Never>?

  package init(_ start: WatchStart) {
    self.start = start
  }

  /// Starts its process and sends it `watch`.
  package func begin() {
    let task = Task { await self.run() }
    lock.withLock { watching = task }
  }

  /// The triggers it has sent since the last read, each its data.
  package func take() -> [JSONValue] {
    lock.withLock {
      defer { triggers = [] }
      return triggers
    }
  }

  /// Its signal is disarmed: `unwatch` is sent, once, to the process handling its
  /// `watch`, unless that has ended already.
  package func unwatch() {
    let ready = lock.withLock { () -> ((any HandlerChannel), String)? in
      guard !unwatched else { return nil }
      unwatched = true
      guard !watchEnded, let process, let watchID else { return nil }
      unwatchSent = true
      return (process, watchID)
    }
    guard let (process, id) = ready else { return }
    sendUnwatch(process, id)
  }

  /// Waits until its watch and its process have ended.
  package func ended() async {
    let (watching, unwatching) = lock.withLock { (self.watching, self.unwatching) }
    await watching?.value
    await unwatching?.value
    if let later = lock.withLock({ self.unwatching }), later != unwatching { await later.value }
  }

  private var isUnwatched: Bool { lock.withLock { unwatched } }

  private func run() async {
    let process: any HandlerChannel
    do {
      process = try await HandlerChannels.start(
        implementation: start.implementation, sandbox: start.sandbox.map(HandlerSandbox.step),
        environment: start.environment, log: start.output,
        temporaryRoot: start.temporaryRoot, helloTimeLimit: start.helloLimit)
    } catch {
      if !isUnwatched { fail("its handler couldn't start: \(error)") }
      return
    }
    let early = lock.withLock { () -> Bool in
      self.process = process
      return unwatched
    }
    if early {
      await process.endChannel()
      return
    }
    var properties: [String: JSONValue] = [
      "arguments": .array(start.arguments), "context": start.context,
    ]
    if let given = start.process { properties["process"] = given }
    do {
      let answer = try await process.send(
        provider: .watchable, action: "watch", phase: start.phase, name: start.name,
        properties: properties, responder: WatchResponder(watch: self),
        assigned: { id in self.assigned(id, process) })
      if !isUnwatched {
        fail(
          "its watch ended by itself"
            + (answer.error.map { ", with an error: \($0)" } ?? "")
            + ", before its signal was disarmed: a watcher watches until what armed its "
            + "signal ends")
      }
    } catch {
      if !isUnwatched { fail("its watch failed: \(error)") }
    }
    // An unwatch sent ends the process once it's answered and this is.
    if !watchHasEnded() { await process.endChannel() }
  }

  /// Its `watch` is answered, or has failed: no `unwatch` is sent after this. Whether one
  /// was sent before.
  func watchHasEnded() -> Bool {
    lock.withLock {
      watchEnded = true
      return unwatchSent
    }
  }

  /// The `watch`'s id, given once all of it is written: an `unwatch` asked for before
  /// then is sent now, so it never goes ahead of its `watch`, unless the watch has
  /// ended already (docs/extensions/extension-protocol.md § "Watching").
  private func assigned(_ id: String, _ process: any HandlerChannel) {
    if unwatchesOnAssignment(id) { sendUnwatch(process, id) }
  }

  /// Records the `watch`'s id: whether an `unwatch` asked for early is to be sent now.
  func unwatchesOnAssignment(_ id: String) -> Bool {
    lock.withLock { () -> Bool in
      watchID = id
      guard unwatched, !unwatchSent, !watchEnded else { return false }
      unwatchSent = true
      return true
    }
  }

  /// docs/extensions/extension-protocol.md § "Watching" - one that doesn't answer within
  /// its time is ended as a process wrappa stops is, with a warning, failing nothing.
  private func sendUnwatch(_ process: any HandlerChannel, _ id: String) {
    let start = self.start
    let task = Task {
      do {
        _ = try await process.send(
          provider: .watchable, action: "unwatch", phase: start.phase, name: start.name,
          properties: ["watch": .string(id)], responder: WatchResponder(watch: self),
          timeLimit: start.unwatchLimit)
        // Its watch is answered next: given the same time, or it's ended.
        let watching = lock.withLock { self.watching }
        let answered = await Self.within(start.unwatchLimit) { await watching?.value }
        if !answered {
          start.warn(
            "the watchable \(start.name)'s handler answered unwatch, but not its watch, "
              + "within \(Self.shown(start.unwatchLimit)), so it was ended")
        }
      } catch {
        start.warn(
          "the watchable \(start.name)'s handler didn't answer unwatch within "
            + "\(Self.shown(start.unwatchLimit)), so it was ended: \(error)")
      }
      await process.endChannel()
    }
    lock.withLock { unwatching = task }
  }

  /// A trigger: its data checked against its fields, kept to trigger the signal; one
  /// after `unwatch` answered `ok` and dropped; one that doesn't fit answered with an
  /// error, failing what armed the signal.
  fileprivate func triggered(_ data: JSONValue) throws -> [String: JSONValue] {
    if isUnwatched { return ["ok": true] }
    guard data.objectValue != nil else {
      let problem = "a trigger's data is an object of its fields, not \(data.jsonText)"
      fail(problem)
      throw WatchRefused(problem)
    }
    if let problem = Schema(json: start.fields).problem(with: data) {
      let message = "a trigger's data doesn't fit its fields: \(problem)"
      fail(message)
      throw WatchRefused(message)
    }
    lock.withLock { triggers.append(data) }
    return ["ok": true]
  }

  private func fail(_ message: String) {
    let first = lock.withLock { () -> Bool in
      defer { failedOnce = true }
      return !failedOnce
    }
    if first { start.failed("the watchable \(start.name)'s watch: \(message)") }
  }

  /// Whether `body` ended within `limit`.
  private static func within(_ limit: Duration, _ body: @escaping @Sendable () async -> Void)
    async -> Bool
  {
    await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        await body()
        return true
      }
      group.addTask {
        try? await Task.sleep(for: limit)
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }

  private static func shown(_ duration: Duration) -> String {
    "\(duration.components.seconds) s"
  }
}

/// A watch's handler's own requests: `trigger` only.
private struct WatchResponder: HandlerResponder {
  let watch: HandlerWatch

  func answer(_ request: HandlerRequest) async throws -> [String: JSONValue] {
    guard request.action == "trigger" else {
      throw WatchRefused(
        "asked for \(request.action) while it watches, where wrappa answers only trigger")
    }
    return try watch.triggered(request.properties["data"] ?? .null)
  }

  func call(instruction: String, options: JSONValue, arguments: JSONValue) async throws
    -> JSONValue
  {
    throw WatchRefused("asked for call while it watches, where wrappa answers only trigger")
  }
}

private struct WatchRefused: Error, CustomStringConvertible {
  var description: String
  init(_ description: String) { self.description = description }
}

/// A registered watchable's watch as its signal's watcher: its triggers read each time
/// the watchers are, and `unwatch` sent once it's disarmed.
package struct HandlerWatchProbe: WatcherProbe {
  package let watch: HandlerWatch

  package init(_ watch: HandlerWatch) {
    self.watch = watch
  }

  package mutating func read(now: Date, final: Bool) -> [Found] {
    watch.take().map { data in (data.objectValue ?? [:]).mapValues { JSONFound.json($0) } }
  }

  package func disarmed() {
    watch.unwatch()
  }

  package var carriesOn: Bool { false }
}
