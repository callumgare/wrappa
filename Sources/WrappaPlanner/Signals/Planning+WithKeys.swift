import WrappaExtensionKit
import WrappaSyntax

// A `WITH`'s `ON`s in its step's key: those that can end the statement, and all that leads
// to them (docs/building/what-builds-keep.md § "What makes a step run again").
extension Planning {
  /// Each `ON` holding one of the statement's commands, as the step's key holds it.
  func keyed(_ listeners: [WithListener]) -> [JSONValue] {
    let beside = signals.active.compactMap { active -> PlannedListener? in
      guard let index = active.runtime else { return nil }
      var listener = signals.listeners[index]
      listener.states = [0: stateValues(active.stateReads)]
      return listener
    }
    let all = listeners.map(\.planned) + beside
    return listeners.map(\.planned).filter { !Self.commands(in: $0.body).isEmpty }
      .map { keyed($0, among: all, following: []) }
  }

  /// What an `ON` listens to, its condition, its body and the states they read.
  /// `following` are the signals followed to it, each followed once.
  private func keyed(
    _ listener: PlannedListener, among all: [PlannedListener], following: Set<String>
  ) -> JSONValue {
    var json: [String: JSONValue] = [
      "on": heard(listener, among: all, following: following),
      "body": .array(listener.body.compactMap(Self.keyed)),
    ]
    json["when"] = listener.when
    let states = listener.states.values.first ?? [:]
    if !states.isEmpty { json["states"] = .object(states) }
    return .object(json)
  }

  private func heard(
    _ listener: PlannedListener, among all: [PlannedListener], following: Set<String>
  ) -> JSONValue {
    guard let watcher = listener.watcher else {
      return signal(listener.key, among: all, following: following)
    }
    return heard(watcher, among: all, following: following)
  }

  /// A watcher by its words; a `QUIET` with what each of its signals is.
  private func heard(
    _ watcher: PlannedWatcher, among all: [PlannedListener], following: Set<String>
  ) -> JSONValue {
    let json = launchWatcherJSON(watcher)
    guard case .quiet(let keys, _) = watcher.kind else { return json }
    return json.setting(
      "signals",
      .array(
        keys.map { key in
          if let own = all.first(where: { $0.key == key && $0.watcher != nil }) {
            return heard(own, among: all, following: following)
          }
          return signal(key, among: all, following: following)
        }))
  }

  /// A named signal: its name, its watcher, and each `ON` that triggers it.
  private func signal(
    _ key: String, among all: [PlannedListener], following: Set<String>
  ) -> JSONValue {
    var json: [String: JSONValue] = ["signal": .string(signals.decls[key]?.name ?? "")]
    guard !following.contains(key) else { return .object(json) }
    let next = following.union([key])
    let watcher =
      signals.decls[key]?.planned ?? signals.nextStepSignals.first { $0.key == key }?.watcher
    if let watcher { json["watcher"] = heard(watcher, among: all, following: next) }
    let causes = all.filter { Self.triggers(in: $0.body).contains(key) }
    if !causes.isEmpty {
      json["triggered-by"] = .array(causes.map { keyed($0, among: all, following: next) })
    }
    return .object(json)
  }

  private static func triggers(in nodes: [ListenerNode]) -> [String] {
    nodes.flatMap { node -> [String] in
      switch node {
      case .trigger(let key, _, _, _): return [key]
      case .branches(let branches, _): return branches.flatMap { triggers(in: $0.body) }
      case .command, .statement: return []
      }
    }
  }

  /// A body's commands and triggers, and the conditions they're under.
  private static func keyed(_ node: ListenerNode) -> JSONValue? {
    switch node {
    case .statement: return nil
    case .trigger(_, let signal, let fields, _):
      return ["TRIGGER": .string(signal), "fields": .object(fields)]
    case .command(.stop, _): return "STOP"
    case .command(.ready, _): return "READY"
    case .command(.fail(let reason), _): return ["FAIL": reason ?? .null]
    case .branches(let branches, _):
      return [
        "IF": .array(
          branches.map {
            [
              "condition": $0.condition ?? .null, "body": .array($0.body.compactMap(keyed)),
            ]
          })
      ]
    }
  }
}
