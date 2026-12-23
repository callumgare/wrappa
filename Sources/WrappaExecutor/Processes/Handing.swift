import Darwin
import Foundation

/// Programs a command runner's work for a `RUN` handed to started processes with
/// `belongs-to`, one lineage for each process they were handed to, with everything they
/// start, before and after: told apart from the rest of the `RUN`'s step by their parents,
/// and by a process group or session of their own (one no other of the step's processes
/// was in when they were handed over), so a child that outlives its parent is still
/// found. Each time it's asked, what it finds is remembered, so a child seen once stays
/// found though its parent ends.
/// - docs/internals/sandbox-and-processes.md § "Programs a handler names"
package struct Lineages<Key: Hashable & Sendable>: Sendable {
  private struct Lineage: Sendable {
    var known: Set<ProcessIdentity> = []
    var groups: Set<pid_t> = []
    var sessions: Set<pid_t> = []
  }

  /// The keys in the order they were first handed programs: a process two could claim
  /// by its group or session goes to the first.
  private var order: [Key] = []
  private var lineages: [Key: Lineage] = [:]

  package init() {}

  package var isEmpty: Bool { lineages.values.allSatisfy(\.known.isEmpty) }
  /// How many processes were handed programs.
  package var count: Int { order.count }
  /// Whether `key` was handed any.
  package func contains(_ key: Key) -> Bool { lineages[key] != nil }

  /// Hands programs to `key`'s lineage, among `members`, every process of the step's
  /// alive now: those of `pids` that aren't among them, when any aren't, and none is
  /// added. A program handed before to another key is moved, and its group and session
  /// are no longer that one's own.
  package mutating func add(_ pids: [pid_t], to key: Key, among members: [ProcessRelations])
    -> [pid_t]
  {
    let byPid = Dictionary(members.map { ($0.identity.pid, $0) }) { one, _ in one }
    let refused = pids.filter { byPid[$0] == nil }
    guard refused.isEmpty else { return refused }
    let handed = pids.compactMap { byPid[$0] }
    let identities = Set(handed.map(\.identity))
    for other in order where other != key {
      lineages[other]?.known.subtract(identities)
      for program in handed {
        lineages[other]?.groups.remove(program.group)
        lineages[other]?.sessions.remove(program.session)
      }
    }
    if lineages[key] == nil {
      order.append(key)
      lineages[key] = Lineage()
    }
    lineages[key]?.known.formUnion(identities)
    // What's this key's already, so a group or session it shares with them isn't counted
    // as another's.
    let found = Set(split(members).handed[key] ?? [])
    let others = members.filter { !found.contains($0.identity.pid) }
    for program in handed {
      if !others.contains(where: { $0.group == program.group }) {
        lineages[key]?.groups.insert(program.group)
      }
      if !others.contains(where: { $0.session == program.session }) {
        lineages[key]?.sessions.insert(program.session)
      }
    }
    return refused
  }

  /// Splits the step's processes alive now into those handed to each key, with what they
  /// started, and the step's own; what's found handed is remembered.
  package mutating func split(_ members: [ProcessRelations])
    -> (handed: [Key: [pid_t]], own: [pid_t])
  {
    guard !isEmpty else { return ([:], members.map(\.identity.pid)) }
    var owner: [pid_t: Key] = [:]
    for key in order {
      guard let known = lineages[key]?.known else { continue }
      for member in members where owner[member.identity.pid] == nil {
        if known.contains(member.identity) { owner[member.identity.pid] = key }
      }
    }
    var grew = true
    while grew {
      grew = false
      // A child is its parent's first; a group or session only for what no parent claims.
      for member in members where owner[member.identity.pid] == nil {
        if let key = owner[member.parent] {
          owner[member.identity.pid] = key
          grew = true
        }
      }
      if grew { continue }
      for member in members where owner[member.identity.pid] == nil {
        let key = order.first { key in
          guard let lineage = lineages[key] else { return false }
          return lineage.groups.contains(member.group) || lineage.sessions.contains(member.session)
        }
        if let key {
          owner[member.identity.pid] = key
          grew = true
        }
      }
    }
    let alive = Set(members.map(\.identity))
    var handed: [Key: [pid_t]] = [:]
    var own: [pid_t] = []
    for member in members {
      if let key = owner[member.identity.pid] {
        handed[key, default: []].append(member.identity.pid)
      } else {
        own.append(member.identity.pid)
      }
    }
    for key in order {
      let known = (lineages[key]?.known ?? []).filter { alive.contains($0) || $0.isAlive }
      let found = members.filter { owner[$0.identity.pid] == key }.map(\.identity)
      lineages[key]?.known = known.union(found)
    }
    return (handed, own)
  }
}

/// What a `RUN`'s step handed to started processes, kept apart from its own: each
/// process's share, and once the step is sealed (its own has ended), all that's left of
/// it, as nothing else of it is left by then. What no lineage finds once it's sealed
/// (a child that left its session through a parent that ended before it was ever looked
/// at) is each process's, as it can only have come from what was handed over.
/// - docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs"
/// - docs/internals/sandbox-and-processes.md § "Programs a handler names"
package final class Handing: Sendable {
  private struct State {
    var lineages = Lineages<ObjectIdentifier>()
    var sealed = false
    var tracking: Task<Void, Never>?
  }

  private let state = Locked(State())
  /// The step's processes alive now, handed over or not, given whether it's sealed.
  private let scan: @Sendable (Bool) -> [pid_t]

  package init(scan: @escaping @Sendable (_ sealed: Bool) -> [pid_t]) {
    self.scan = scan
  }

  /// Whether anything was handed over.
  package var hasHandedOver: Bool { !state.get().lineages.isEmpty }
  package var isSealed: Bool { state.get().sealed }

  /// Hands `pids` to `key`, among `members`, the step's processes alive now (each read
  /// once, as `Handing.relations` reads it): those of `pids` that aren't among them, when
  /// any aren't, and none is handed. What's handed is looked at every 0.25 s from then on,
  /// so a child it starts is found before its parent ends and it's reparented.
  package func handOver(
    _ pids: [pid_t], to key: ObjectIdentifier, among members: [ProcessRelations]
  ) -> [pid_t] {
    var refused: [pid_t] = []
    state.update {
      refused = $0.lineages.add(pids, to: key, among: members)
      if $0.tracking == nil && !$0.lineages.isEmpty {
        $0.tracking = Task { [weak self] in
          while !Task.isCancelled {
            await pause(0.25)
            guard let self else { return }
            _ = self.split()
          }
        }
      }
    }
    return refused
  }

  /// Its step's own has ended: whatever's left of it is the started processes'. It's
  /// still looked at while more than one shares it, so each keeps what's its own.
  package func seal() {
    state.update {
      $0.sealed = true
      if $0.lineages.count <= 1 {
        $0.tracking?.cancel()
        $0.tracking = nil
      }
    }
  }

  /// Nothing more needs looking at: every holder is done.
  package func stopTracking() {
    state.update {
      $0.tracking?.cancel()
      $0.tracking = nil
    }
  }

  /// The step's processes alive now, split by who they're handed to; once sealed, what
  /// no lineage finds is each process's, and nothing is its own.
  private func split(_ pids: [pid_t]? = nil) -> (handed: [ObjectIdentifier: [pid_t]], own: [pid_t])
  {
    let sealed = state.get().sealed
    let all = pids ?? scan(sealed)
    guard hasHandedOver else { return ([:], all) }
    let members = all.compactMap(ProcessRelations.init)
    var found: (handed: [ObjectIdentifier: [pid_t]], own: [pid_t]) = ([:], [])
    state.update { found = $0.lineages.split(members) }
    guard sealed else { return found }
    for key in found.handed.keys { found.handed[key]?.append(contentsOf: found.own) }
    return (found.handed, [])
  }

  /// The step's own of `pids`, its processes alive now: those not handed over.
  package func own(of pids: [pid_t]) -> [pid_t] {
    hasHandedOver ? split(pids).own : (state.get().sealed ? [] : pids)
  }

  /// The step's own alive now.
  package func own() -> [pid_t] {
    let sealed = state.get().sealed
    return hasHandedOver ? split().own : (sealed ? [] : scan(sealed))
  }

  /// What's handed to `key` alive now, with what it started.
  package func handed(to key: ObjectIdentifier) -> [pid_t] {
    guard hasHandedOver else { return [] }
    let found = split()
    if let mine = found.handed[key] { return mine }
    // Once sealed, what no lineage found is each process's, even one whose own has ended.
    let now = state.get()
    return now.sealed && now.lineages.contains(key) ? found.own : []
  }

  /// Everything handed over alive now, to any process.
  package func allHanded() -> [pid_t] {
    guard hasHandedOver else { return [] }
    return Array(Set(split().handed.values.joined()))
  }

  /// A process's relations, read once, and only when `isMember` says it's the step's:
  /// read before the check and confirmed after it, so the identity kept is the process
  /// that was checked, never one that took its pid between
  /// (docs/internals/sandbox-and-processes.md § "Programs a handler names").
  package static func relations(
    of pid: pid_t, isMember: (pid_t) -> Bool
  ) -> ProcessRelations? {
    guard let before = ProcessRelations(pid), isMember(pid),
      ProcessRelations(pid)?.identity == before.identity
    else { return nil }
    return before
  }
}

/// Who holds what a step handed over, for each process's share to reach.
package protocol HandingOwner: AnyObject, Sendable {
  func handedMembers(to key: ObjectIdentifier) -> [pid_t]
  /// Kills what's handed to `key`, so none starts another meanwhile: what's still alive
  /// after.
  func killHanded(to key: ObjectIdentifier) async -> [pid_t]
  func retainHanded()
  func releaseHanded()
}

/// One started process's share of what a step handed over: what it ends when it's
/// stopped, and holds on to until it's done
/// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
package struct HandedShare: Sendable {
  package let key: ObjectIdentifier
  package let owner: any HandingOwner

  package init(key: ObjectIdentifier, owner: any HandingOwner) {
    self.key = key
    self.owner = owner
  }

  /// Whether it's the same process's share of the same step's.
  package func isSame(as other: HandedShare) -> Bool {
    key == other.key && owner === other.owner
  }

  /// Those alive now, with everything they started.
  package func handedMembers() -> [pid_t] { owner.handedMembers(to: key) }
  /// Kills those alive, so none starts another meanwhile: what's still alive after.
  package func killHanded() async -> [pid_t] { await owner.killHanded(to: key) }
  /// The started process holds on to them until it calls `releaseHanded()`.
  package func retainHanded() { owner.retainHanded() }
  /// The started process is done with them.
  package func releaseHanded() { owner.releaseHanded() }
}
