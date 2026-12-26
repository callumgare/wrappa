import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

/// Arming a build's watchers (docs/wrapp/states-and-signals.md § "Arming a signal").
extension SignalBus {
  /// A signal with no parameters armed by its declaration, or an `ON`'s watcher written
  /// in place, in the tree of the stage it's in; a top level's, with a target, has no
  /// tree, and never reads one. One armed again in a stage built `FROM` the stage that
  /// armed it carries on with that stage's watcher, in this tree.
  func arm(_ arming: PlannedArming, contents: URL?) {
    guard !closed else { return }
    let owner: ArmOwner = arming.wholeBuild ? .build : .stage(arming.stage ?? "")
    if !arming.wholeBuild, let carried = parked.removeValue(forKey: arming.key) {
      var probe = carried.probe
      if let old = carried.contents, let contents { probe.rebase(from: old, to: contents) }
      watchers.add(
        BuildWatcher(
          key: arming.key, owner: owner, probe: probe, contents: contents,
          at: WatcherPlace(at: arming.watcher.at, run: carried.run)))
      return
    }
    add(arming.key, arming.watcher, owner: owner, contents: contents, params: [:])
  }

  /// A signal a step arms with its process (`--monitor-process`, and a `--ready-when`,
  /// `--fail-when` or `--done-when` given one with parameters). One a `START` arms ends
  /// with its process.
  func arm(
    _ signal: StepSignal, process: MonitoredProcess, owner: ArmOwner, contents: URL,
    endsWithProcess: Bool, run: Int?
  ) {
    guard !closed, let watcher = signal.watcher else { return }
    let params = signal.processParam.map { [$0: process] } ?? [:]
    add(
      signal.key, watcher, owner: owner, contents: contents, params: params,
      endsWith: endsWithProcess ? process : nil, run: run)
  }

  func add(
    _ key: String, _ watcher: PlannedWatcher, owner: ArmOwner, contents: URL?,
    params: [String: MonitoredProcess], endsWith: MonitoredProcess? = nil, run: Int? = nil
  ) {
    // QUIET is armed while any of its signals is: it's worked out as they're polled. A
    // declared one is known from the start.
    if case .quiet(let members, let seconds) = watcher.kind {
      guard signals[key] == nil else { return }
      // One in a WITH, as its key says, is quiet from its statement's start.
      watchers.addQuiet(
        key, members: Set(members), seconds: seconds, alwaysCounts: key.hasPrefix("with:"))
      quietPlaces[key] = (WatcherPlace(at: watcher.at, run: run), owner)
      return
    }
    var arming = stepRunning
    if case .step(let number) = owner { arming = number }
    do {
      let probe = try makeProbe(
        watcher, key: key, contents: contents, params: params, step: arming)
      watchers.add(
        BuildWatcher(
          key: key, owner: owner, probe: probe, endsWith: endsWith, contents: contents,
          at: WatcherPlace(at: watcher.at, run: run)))
    } catch {
      warn("this watcher can't watch: \(error.message)", watcher.at)
    }
  }
}
