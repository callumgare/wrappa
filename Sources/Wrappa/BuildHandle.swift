import Foundation
import WrappaExtensionKit

/// A build started with `startBuild`, which outlives the task that started it: its events,
/// its result, and cancelling it (docs/swift-api.md § "Building").
public final class BuildHandle: Sendable {
  /// The builder's events, in one stream, in order. It has one consumer.
  public let events: BuildEvents
  private let task: Task<StagedApp, any Error>
  private let started: StartedFlag

  init(task: Task<StagedApp, any Error>, events: BuildEvents, started: StartedFlag) {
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

  /// The app built, staged, or installed when the build had a destination; or why it wasn't.
  public var result: StagedApp {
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
      guard event.kind == .signalTriggered, event.signal == signal, let data = event.data else {
        return nil
      }
      return try JSONDecoder().decode(Data.self, from: Foundation.Data(data.jsonText.utf8))
    }
  }
}

/// The events not yet read, for a started build's one consumer.
///
/// Each is kept in order, in a queue read from its front; the `output` lines unread are
/// kept in a queue of their own, oldest first, so the oldest is found at once when one
/// is dropped. A dropped line leaves a gap, skipped when read, or becomes its source's
/// `output-dropped` event, so dropping one takes the same time however many are kept.
final class EventBuffer: @unchecked Sendable {
  /// The most `output` events kept unread.
  static let outputKept = 10_000

  private let lock = NSLock()
  /// The events, by their place in the build's stream: nil for a dropped line.
  private var events = Queue<BuildEvent?>()
  /// Where each unread `output` line is in `events`, oldest first.
  private var outputs = Queue<Int>()
  /// Each source's unread `output-dropped` event, where it is in `events`.
  private var dropped: [JSONValue: Int] = [:]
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
      let place = events.append(event)
      if event.kind == .output {
        outputs.append(place)
        if outputs.count > limit { dropOldestOutput() }
      }
      return nil
    }
    waiting?.resume(returning: event)
  }

  /// Drops the oldest unread `output` line, counted in an `output-dropped` event in its
  /// place, one for each source, kept where the first line it counts was.
  private func dropOldestOutput() {
    guard let place = outputs.popFirst(), let line = events[place].flatMap({ $0 }) else { return }
    // docs/formats/events.md § "The builder's events" - output-dropped counts a run's, or a
    // started process's, lines.
    var source: [String: JSONValue] = ["run": line.fields["run"] ?? .null]
    if let process = line.fields["process"] { source["process"] = process }
    if let marker = dropped[.object(source)], var counted = events[marker].flatMap({ $0 }) {
      let count = counted.fields["count"]?.intValue ?? 0
      counted.fields["count"] = .number(Double(count + 1))
      events[marker] = counted
      events[place] = .some(nil)
    } else {
      events[place] = BuildEvent(
        kind: .outputDropped, build: line.build, time: line.time,
        fields: source.merging(["count": 1]) { $1 })
      dropped[.object(source)] = place
    }
  }

  /// The next event; nil once the build has ended and every event has been read.
  func next() async -> BuildEvent? {
    await withCheckedContinuation { continuation in
      let ready: BuildEvent?? = lock.withLock {
        while let (place, entry) = events.popFirstWithPlace() {
          guard let event = entry else { continue }
          if event.kind == .output {
            _ = outputs.popFirst()
          } else if event.kind == .outputDropped {
            var source = event.fields
            source["count"] = nil
            if dropped[.object(source)] == place { dropped[.object(source)] = nil }
          }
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

/// A first-in, first-out queue, each item numbered by its place from the first ever
/// added, read from its front and changed in place, each in constant time (amortized).
struct Queue<Element> {
  private var items: [Element] = []
  private var head = 0
  /// The place of `items[0]`.
  private var base = 0

  var count: Int { items.count - head }

  /// Adds an item at the back; returns its place.
  @discardableResult
  mutating func append(_ item: Element) -> Int {
    items.append(item)
    return base + items.count - 1
  }

  mutating func popFirst() -> Element? {
    popFirstWithPlace()?.1
  }

  mutating func popFirstWithPlace() -> (Int, Element)? {
    guard head < items.count else { return nil }
    let item = items[head]
    let place = base + head
    head += 1
    // What's been read is let go of once it's most of what's kept.
    if head >= 1024 && head * 2 >= items.count {
      items.removeFirst(head)
      base += head
      head = 0
    }
    return (place, item)
  }

  /// The item at a place still in the queue; nil for one read already.
  subscript(place: Int) -> Element? {
    get {
      let index = place - base
      return index >= head && index < items.count ? items[index] : nil
    }
    set {
      let index = place - base
      guard index >= head && index < items.count, let newValue else { return }
      items[index] = newValue
    }
  }
}

/// A flag set once, from any thread.
final class StartedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  func set() { lock.withLock { value = true } }
  var isSet: Bool { lock.withLock { value } }
}
