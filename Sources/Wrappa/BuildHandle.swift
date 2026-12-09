import Foundation
import WrappaExtensionKit

/// A build started with `startBuild`, which outlives the task that started it: its events,
/// its result, and cancelling it (docs/swift-api.md § "Building").
public final class BuildHandle: Sendable {
  /// The builder's events, in one stream, in order. It has one consumer.
  public let events: BuildEvents
  private let task: Task<BuiltApp, any Error>
  private let started: StartedFlag

  init(task: Task<BuiltApp, any Error>, events: BuildEvents, started: StartedFlag) {
    self.task = task
    self.events = events
    self.started = started
  }

  /// Cancels the build: its processes are stopped as `STOP` does, its session stores and
  /// staging removed, its locks released, and `result` throws `CancellationError`. The only
  /// way to cancel it: a task awaiting `result` that's cancelled doesn't.
  public func cancel() {
    task.cancel()
  }

  /// The app built, or why it wasn't.
  public var result: BuiltApp {
    get async throws { try await task.value }
  }

  /// Whether the build started its first step.
  public var startedFirstStep: Bool { started.isSet }
}

/// A started build's events: every event but `output` kept until it's read; `output` kept
/// up to the newest 10,000, older lines dropped with an `output-dropped` event saying how
/// many (docs/swift-api.md § "Building" - nothing that matters is dropped).
public struct BuildEvents: AsyncSequence, Sendable {
  public typealias Element = BuildEvent
  let buffer: EventBuffer

  public func makeAsyncIterator() -> Iterator {
    Iterator(buffer: buffer)
  }

  public struct Iterator: AsyncIteratorProtocol {
    let buffer: EventBuffer

    public mutating func next() async throws -> BuildEvent? {
      await buffer.next()
    }
  }

  /// A typed view of one signal: each trigger's data decoded, in order, a transformation
  /// of this stream, read instead of it.
  public func triggers<Data: Decodable & Sendable>(
    of signal: String, as type: Data.Type = Data.self
  ) -> AsyncThrowingCompactMapSequence<BuildEvents, Data> {
    compactMap { event in
      guard event.kind == .trigger, event.signal == signal, let data = event.data else {
        return nil
      }
      return try JSONDecoder().decode(Data.self, from: Foundation.Data(data.jsonText.utf8))
    }
  }
}

/// The events not yet read, for a started build's one consumer.
final class EventBuffer: @unchecked Sendable {
  /// The most `output` events kept unread.
  static let outputKept = 10_000

  private let lock = NSLock()
  private var events: [BuildEvent] = []
  private var outputs = 0
  private var finished = false
  private var waiter: CheckedContinuation<BuildEvent?, Never>?
  let limit: Int

  init(limit: Int = EventBuffer.outputKept) {
    self.limit = limit
  }

  func append(_ event: BuildEvent) {
    let waiting: CheckedContinuation<BuildEvent?, Never>? = lock.withLock {
      if let waiter {
        self.waiter = nil
        return waiter
      }
      events.append(event)
      if event.kind == .output {
        outputs += 1
        if outputs > limit { dropOldestOutput() }
      }
      return nil
    }
    waiting?.resume(returning: event)
  }

  /// Drops the oldest unread `output` line, counted in an `output-dropped` event in its
  /// place, one for each source, kept where the first line it counts was.
  private func dropOldestOutput() {
    guard let index = events.firstIndex(where: { $0.kind == .output }) else { return }
    let dropped = events[index]
    outputs -= 1
    let source = dropped.fields["source"] ?? .null
    if let marker = events.firstIndex(where: {
      $0.kind == .outputDropped && $0.fields["source"] == source
    }) {
      let count = events[marker].fields["count"]?.intValue ?? 0
      events[marker].fields["count"] = .number(Double(count + 1))
      events.remove(at: index)
    } else {
      events[index] = BuildEvent(
        kind: .outputDropped, build: dropped.build, time: dropped.time,
        fields: ["source": source, "count": 1])
    }
  }

  /// The next event; nil once the build has ended and every event has been read.
  func next() async -> BuildEvent? {
    await withCheckedContinuation { continuation in
      let ready: BuildEvent?? = lock.withLock {
        if !events.isEmpty {
          let event = events.removeFirst()
          if event.kind == .output { outputs -= 1 }
          return .some(event)
        }
        if finished { return .some(nil) }
        waiter = continuation
        return nil
      }
      if let ready { continuation.resume(returning: ready) }
    }
  }

  /// The build has ended: no more events come.
  func finish() {
    let waiting: CheckedContinuation<BuildEvent?, Never>? = lock.withLock {
      finished = true
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume(returning: nil)
  }
}

/// A flag set once, from any thread.
final class StartedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  func set() { lock.withLock { value = true } }
  var isSet: Bool { lock.withLock { value } }
}
