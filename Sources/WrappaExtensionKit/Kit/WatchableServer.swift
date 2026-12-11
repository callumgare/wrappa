import Foundation

// How the kit answers a watchable's actions: `signature`, `watch` and `unwatch`
// (docs/extensions/extension-protocol.md § "Watching").

// MARK: Watchables

struct WatchableServer<Watchable: WrappaWatchable> {
  let watches: Watches

  func answer(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    switch request.action {
    case "signature":
      let signature = Signature.declared(by: Watchable(), name: Watchable.keyword)
      return [
        "signature": [
          "arguments": signature.argumentsSchema,
          "fields": Schema(json: [
            "type": "object", "properties": .object(Watchable.fields.mapValues(\.json)),
          ]).hoistingDefs().json,
          "needs": Watchable.needs,
        ]
      ]
    case "watch":
      return try await watch(request, peer: peer)
    case "unwatch":
      if let watch = request.properties["watch"]?.stringValue {
        await watches.unwatch(watch, by: request.id)
      }
      return [:]
    default:
      throw Recording.noAction(Watchable.keyword, request)
    }
  }

  /// Watches until unwatched: the body cancelled then, its `unwatch` answered, and then
  /// this, the `watch` (docs/extensions/extension-protocol.md § "Watching").
  private func watch(_ request: HandlerRequest, peer: any HandlerPeer) async throws
    -> [String: JSONValue]
  {
    let watchable = Watchable()
    try SlotFilling.fill(
      watchable,
      from: InstructionUse(
        options: [], arguments: request.properties["arguments"]?.arrayValue ?? []),
      subject: Watchable.keyword)
    let id = request.id
    let context = RequestContext(request.properties["context"])
    // A core module's, in-process: held to what its watchable declares it needs.
    let held = (peer as? any HostingPeer).map { hosting in
      HeldWorkContext(
        phase: request.phase == .launch ? .launch : .build, usedIn: context.usedIn,
        folder: context.folder, tree: nil, granted: Watchable.needs, peer: peer,
        host: hosting.host)
    }
    let watching = Watching(
      context: context, process: request.properties["process"], held: held
    ) { data in
      _ = try await peer.request("trigger", ["watch": .string(id), "data": .object(data)])
    }
    watches.begin(id)
    let body = Task { () -> (any Error)? in
      do {
        try await watchable.watch(watching)
        return nil
      } catch {
        return error
      }
    }
    // A body that fails before it's unwatched ends the watch with its error.
    let failing = Task {
      if let error = await body.value, !Task.isCancelled, !(error is CancellationError) {
        watches.fail(id, error)
      }
    }
    let ended = await watches.wait(id)
    body.cancel()
    _ = await body.value
    failing.cancel()
    switch ended {
    case .failed(let error):
      watches.finish(id)
      throw error
    case .unwatched(let unwatch):
      watches.finish(id)
      // Answered after the unwatch's response is on its way.
      await watches.waitUntilSent(unwatch)
      return [:]
    }
  }
}

/// The watches in progress, by their request's id, and the responses sent, so a watch is
/// answered only after its `unwatch` is.
package final class Watches: @unchecked Sendable {
  enum Ended {
    case unwatched(String)
    case failed(any Error)
  }

  private struct Entry {
    var ended: Ended?
    var waiter: CheckedContinuation<Ended, Never>?
    /// The unwatch waiting for the body to stop.
    var stopped: [CheckedContinuation<Void, Never>] = []
  }

  private let lock = NSLock()
  private var entries: [String: Entry] = [:]
  /// Watches answered already, which an unwatch crossing their answer finds.
  private var finished: Set<String> = []
  /// The unwatches whose responses a watch waits to follow.
  private var awaited: Set<String> = []
  private var sent: Set<String> = []
  private var sentWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

  package init() {}

  func begin(_ watch: String) {
    lock.withLock { entries[watch] = entries[watch] ?? Entry() }
  }

  /// Ends a watch, once: the first of an unwatch and a failure.
  private func end(_ watch: String, _ ended: Ended) {
    let waiter: CheckedContinuation<Ended, Never>? = lock.withLock {
      var entry = entries[watch] ?? Entry()
      guard entry.ended == nil else { return nil }
      entry.ended = ended
      let waiter = entry.waiter
      entry.waiter = nil
      entries[watch] = entry
      return waiter
    }
    waiter?.resume(returning: ended)
  }

  func fail(_ watch: String, _ error: any Error) { end(watch, .failed(error)) }

  /// An `unwatch`: ends the watch, and returns once its body has stopped.
  func unwatch(_ watch: String, by unwatch: String) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let now = lock.withLock {
        // One crossing its watch's answer has nothing to end.
        if finished.contains(watch) { return true }
        awaited.insert(unwatch)
        entries[watch, default: Entry()].stopped.append(continuation)
        return false
      }
      if now { continuation.resume() }
      end(watch, .unwatched(unwatch))
    }
  }

  func wait(_ watch: String) async -> Ended {
    await withCheckedContinuation { continuation in
      let ended: Ended? = lock.withLock {
        if let ended = entries[watch]?.ended { return ended }
        entries[watch, default: Entry()].waiter = continuation
        return nil
      }
      if let ended { continuation.resume(returning: ended) }
    }
  }

  /// The watch's body has stopped: its unwatch is answered.
  func finish(_ watch: String) {
    let stopped = lock.withLock {
      finished.insert(watch)
      return entries.removeValue(forKey: watch)?.stopped ?? []
    }
    for continuation in stopped { continuation.resume() }
  }

  /// A response was sent.
  package func didSend(_ id: String) {
    let waiters = lock.withLock {
      guard awaited.remove(id) != nil else { return [CheckedContinuation<Void, Never>]() }
      sent.insert(id)
      return sentWaiters.removeValue(forKey: id) ?? []
    }
    for waiter in waiters { waiter.resume() }
  }

  func waitUntilSent(_ id: String) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let now = lock.withLock {
        if sent.remove(id) != nil { return true }
        sentWaiters[id, default: []].append(continuation)
        return false
      }
      if now { continuation.resume() }
    }
  }
}
