import Foundation
import WrappaExtensionKit
import WrappaValues

/// A watcher armed: the signal it triggers, by its key, what armed it (`Owner`, which
/// says what disarms it), what it reads, and where it's written (`Place`), as a build or a
/// launch names it (docs/wrapp/states-and-signals.md § "Arming a signal").
package struct ArmedWatcher<Owner: Hashable & Sendable, Place: Sendable>: Sendable {
  package var key: String
  package var owner: Owner
  package var probe: any WatcherProbe
  /// The process whose end disarms it, once read a last time.
  package var endsWith: MonitoredProcess?
  /// The tree its paths in the app are in; nil for one with none.
  package var contents: URL?
  /// Where its watcher is written.
  package var at: Place

  package init(
    key: String, owner: Owner, probe: any WatcherProbe, endsWith: MonitoredProcess? = nil,
    contents: URL? = nil, at: Place
  ) {
    self.key = key
    self.owner = owner
    self.probe = probe
    self.endsWith = endsWith
    self.contents = contents
    self.at = at
  }
}

/// What a build's and a launch's signals share: the watchers armed, read each time
/// they're polled, each `QUIET` worked out from the signals it listens to, the steps
/// waiting for a trigger, and a watcher's data converted by its signal's fields
/// (docs/wrapp/states-and-signals.md § "Signals"). It's a value, held by each one's
/// bus (an actor), which decides what a trigger reaches: a build's `SignalBus` works its
/// `ON`s out at once and follows stages; a launch's `LaunchSession` runs their bodies
/// beside its steps, one trigger at a time, on a strand of their own (a task-local), with
/// their own constants, `FOR` names and failures, the states shared. A watcher armed until
/// its first trigger (`--ready-when`, `--fail-when`) gives no more than one moment a read,
/// however many lines a stalled read finds.
package struct SignalWatchers<Owner: Hashable & Sendable, Place: Sendable>: Sendable {
  package typealias Watcher = ArmedWatcher<Owner, Place>
  package typealias Heard = (key: String, data: JSONValue)

  package var armed: [Watcher] = []
  /// Each `QUIET` signal's: the signals it listens to, and how long it waits.
  package private(set) var quiet: [String: Quiet]
  private var quietSince: [String: Date] = [:]
  private var quietFired: Set<String> = []
  private var waits: [UUID: Wait] = [:]

  package struct Quiet: Sendable {
    package var members: Set<String>
    package var seconds: Double
    /// Whether it counts from where it's added until it's removed, as a `WITH`'s does,
    /// whatever of its signals are armed.
    package var alwaysCounts = false
  }

  private struct Wait: Sendable {
    var keys: Set<String>
    var result: Heard?
    var continuation: CheckedContinuation<Heard?, Never>?
    var cancelled = false
  }

  /// What one read of the watchers found: each watcher's moments, in the order armed, those
  /// in one file's lines in the lines' order, then
  /// each `QUIET` that has had its quiet spell.
  package struct Read {
    package var found: [(key: String, data: Found, at: Place)] = []
    package var quiet: [String] = []

    /// Puts what was found in one file's lines, by whichever watchers, in the lines' own
    /// order, which decides what triggers first: each stays among the moments of that file.
    /// - docs/wrapp/states-and-signals.md § "Events of a statement's own"
    fileprivate mutating func order(by places: [(file: String?, position: UInt64)]) {
      let files = Dictionary(
        grouping: places.indices.filter { places[$0].file != nil }, by: { places[$0].file })
      let before = found
      for indices in files.values {
        let ordered = indices.sorted {
          (places[$0].position, $0) < (places[$1].position, $1)
        }
        for (slot, index) in zip(indices, ordered) { found[slot] = before[index] }
      }
    }
  }

  package init(quiet: [String: (members: Set<String>, seconds: Double)] = [:]) {
    self.quiet = quiet.mapValues { Quiet(members: $0.members, seconds: $0.seconds) }
  }

  package mutating func add(_ watcher: Watcher) {
    armed.append(watcher)
  }

  /// A `QUIET` signal armed where it's reached, as a launch arms its own; or, for one in
  /// a `WITH` (`alwaysCounts`), counting from now until it's removed
  /// (docs/wrapp/states-and-signals.md § "Events of a statement's own").
  package mutating func addQuiet(
    _ key: String, members: Set<String>, seconds: Double, alwaysCounts: Bool = false,
    now: Date = Date()
  ) {
    quiet[key] = Quiet(members: members, seconds: seconds, alwaysCounts: alwaysCounts)
    quietSince[key] = alwaysCounts ? now : nil
    quietFired.remove(key)
  }

  package mutating func removeQuiet(_ key: String) {
    quiet[key] = nil
    quietSince[key] = nil
    quietFired.remove(key)
  }

  /// Disarms every watcher `which` picks.
  package mutating func disarm(where which: (Watcher) -> Bool) {
    for watcher in armed where which(watcher) { watcher.probe.disarmed() }
    armed.removeAll(where: which)
  }

  /// Reads every watcher armed, a last time for each `isFinal` picks and each whose
  /// process has ended, which are then disarmed; then works out each `QUIET`, armed while
  /// any of its signals is, once a quiet spell.
  /// docs/wrapp/states-and-signals.md § "`QUIET`: nothing for a while"
  ///
  /// A watcher `firstOnly` picks (one armed until its first trigger) gives no more than its
  /// first moment, however many a read finds.
  package mutating func read(
    now: Date = Date(), isFinal: (Watcher) -> Bool, firstOnly: (Watcher) -> Bool = { _ in false }
  ) -> Read {
    var read = Read()
    var ended: [Int] = []
    // Asked of each process once, before any is read: its watchers have their last read
    // together, so what it wrote last is found before its end is.
    var finished: [pid_t: Bool] = [:]
    for process in armed.compactMap(\.endsWith) where finished[process.pid] == nil {
      finished[process.pid] = process.finished()
    }
    var places: [(file: String?, position: UInt64)] = []
    for index in armed.indices {
      let watcher = armed[index]
      let processEnded = watcher.endsWith.flatMap { finished[$0.pid] } ?? false
      let final = processEnded || isFinal(watcher)
      var moments = armed[index].probe.readPlaced(now: now, final: final)
      if firstOnly(watcher) { moments = Array(moments.prefix(1)) }
      for moment in moments {
        read.found.append((watcher.key, moment.data, watcher.at))
        places.append((moment.file, moment.position))
      }
      if processEnded { ended.append(index) }
    }
    for index in ended.reversed() { armed.remove(at: index).probe.disarmed() }
    read.order(by: places)
    // What this read found is a trigger now: it restarts the count of each `QUIET`
    // listening before that's worked out, so a spell this read ends isn't a quiet one
    // (and a trigger found with the spell's end doesn't ready it to trigger again).
    let foundKeys = Set(read.found.map(\.key))
    for (key, quiet) in quiet where !quiet.members.isDisjoint(with: foundKeys) {
      quietSince[key] = now
      quietFired.remove(key)
    }
    for (key, quiet) in quiet {
      guard quiet.alwaysCounts || armed.contains(where: { quiet.members.contains($0.key) })
      else {
        quietSince[key] = nil
        quietFired.remove(key)
        continue
      }
      let since = quietSince[key] ?? now
      quietSince[key] = since
      if !quietFired.contains(key) && now.timeIntervalSince(since) >= quiet.seconds {
        quietFired.insert(key)
        read.quiet.append(key)
      }
    }
    return read
  }

  /// A signal triggered: each `QUIET` listening to it starts counting again, and each
  /// wait for it ends with it.
  /// docs/wrapp/states-and-signals.md § "`QUIET`: nothing for a while" - each trigger of one of its signals restarts the count
  package mutating func heard(_ key: String, _ data: JSONValue, now: Date = Date()) {
    for (quietKey, quiet) in quiet where quiet.members.contains(key) {
      quietSince[quietKey] = now
      quietFired.remove(quietKey)
    }
    for (id, wait) in waits where wait.keys.contains(key) && wait.result == nil {
      if let continuation = wait.continuation {
        waits[id] = nil
        continuation.resume(returning: (key, data))
      } else {
        waits[id]?.result = (key, data)
      }
    }
  }

  // MARK: Waiting for a trigger

  /// Starts waiting for the next trigger of any of these signals, from now: a trigger
  /// before it's waited for is kept for it.
  package mutating func expect(_ keys: Set<String>) -> UUID {
    let id = UUID()
    waits[id] = Wait(keys: keys)
    return id
  }

  /// Waits for what `expect` started, with the continuation given: resumed at once with a
  /// trigger already kept, or nil when it was cancelled or `closed`.
  package mutating func park(
    _ id: UUID, closed: Bool, _ continuation: CheckedContinuation<Heard?, Never>
  ) {
    guard var wait = waits[id] else {
      continuation.resume(returning: nil)
      return
    }
    // A trigger that came before it was waited for is kept, even once cancelled.
    if let result = wait.result {
      waits[id] = nil
      continuation.resume(returning: result)
      return
    }
    // Cancelled before it got here, its cancelling found nothing to end.
    guard !wait.cancelled, !closed, !Task.isCancelled else {
      waits[id] = nil
      continuation.resume(returning: nil)
      return
    }
    wait.continuation = continuation
    waits[id] = wait
  }

  package mutating func cancelWait(_ id: UUID) {
    guard var wait = waits[id] else { return }
    if let continuation = wait.continuation {
      waits[id] = nil
      continuation.resume(returning: nil)
    } else {
      wait.cancelled = true
      waits[id] = wait
    }
  }

  /// Every wait ends with nothing heard, and one not yet parked will: the watchers stay
  /// armed.
  package mutating func cancelWaits() {
    for id in Array(waits.keys) { cancelWait(id) }
  }

  /// Nothing's watched, and nothing waits any longer.
  package mutating func close() {
    for watcher in armed { watcher.probe.disarmed() }
    armed = []
    for (id, wait) in waits {
      wait.continuation?.resume(returning: nil)
      waits[id] = nil
    }
  }

  // MARK: Data

  /// A watcher's moment as its signal's data: each field converted to its `FIELD`'s kind
  /// (a regex group is text until a `FIELD` says otherwise), each default filled in, and
  /// the whole checked against the signal's schema; or why it doesn't fit
  /// (docs/wrapp/instructions/signal.md § "SIGNAL").
  package static func data(
    _ found: Found, kinds: [String: JSONValue], defaults: [String: JSONValue], schema: JSONValue
  ) -> Result<JSONValue, DataMismatch> {
    var data: [String: JSONValue] = defaults
    for (field, value) in found {
      switch value {
      case .integer(let number):
        data[field] = .number(Double(number))
      case .json(let value):
        data[field] = value
      case .text(let text):
        let kind = kinds[field]?["type"]?.stringValue
        switch kind {
        case "number", "integer":
          guard let number = WordText.number(text) else {
            return .failure(
              DataMismatch(
                "\(field) is \(kind == "integer" ? "an integer" : "a number"), and the line "
                  + "found \(JSONValue.string(text)) for it"))
          }
          data[field] = .number(number)
        case "boolean":
          guard text == "true" || text == "false" else {
            return .failure(
              DataMismatch(
                "\(field) is true or false, and the line found \(JSONValue.string(text)) for it"
              ))
          }
          data[field] = .bool(text == "true")
        default:
          data[field] = .string(text)
        }
      }
    }
    if let problem = problem(.object(data), schema: schema) {
      return .failure(DataMismatch(problem))
    }
    // docs/wrapp/types.md § "Kinds" - a record's field left out is its default.
    return .success(Schema(json: schema).filled(.object(data)))
  }

  /// Why a trigger's data doesn't fit its signal's schema (its fields' kinds, `--one-of`,
  /// the fields with no default), or isn't a value at all (a number that isn't finite).
  package static func problem(_ data: JSONValue, schema: JSONValue) -> String? {
    for (field, value) in (data.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
      if let number = value.numberValue, !number.isFinite {
        return "field \(field): \(number) isn't a number a value can be"
      }
    }
    return Schema(json: schema).problem(with: data)
  }
}

/// Why a watcher's data doesn't fit its signal's fields.
package struct DataMismatch: Error, Sendable {
  package var message: String

  package init(_ message: String) { self.message = message }
}
