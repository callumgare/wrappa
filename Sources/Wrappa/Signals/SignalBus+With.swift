import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

/// A statement with a `WITH`, while its process is alive, or, for a code instruction's use
/// that isn't run as one, while its work runs: what its `ON`s listen to, and what their
/// commands act on
/// (docs/wrapp/syntax.md § "`WITH`: what's attached to a statement").
struct AttachedStatement: Sendable {
  var step: BuildStep
  /// Its process; nil for a use that isn't run as one.
  var process: MonitoredProcess?
  /// A `RUN --detach`'s process, which its commands stop; nil for any other `RUN`, whose
  /// step waits to be told how it ends.
  var started: StartedProcess?
  /// How a command ended it: the first `STOP` or `FAIL` decides.
  var ending: StepEnding?

  var isDetached: Bool { started != nil }
}

// The `ON`s of a `WITH`, armed with their statement's process, and the commands they give it
// (docs/wrapp/variables-and-signals.md § "Events of a statement's own").
extension SignalBus {
  /// What a `RUN`'s step waits for to be ended by its own command, and a `RUN --detach`'s to be
  /// ready: heard as a signal is, but by nothing else.
  static func endKey(_ step: Int) -> String { "with:\(step):end" }
  static func readyKey(_ step: Int) -> String { "with:\(step):ready" }

  /// The work of a code instruction's use run as a process is about to start: its events
  /// are heard before it says which program it started.
  func listenForEvents(of step: Int) {
    guard !closed else { return }
    hearsEvents.insert(step)
  }

  /// A code instruction's work triggered one of its instruction's events, its data checked:
  /// a moment for each `ON` of it in the use's `WITH`, heard at once. No one else hears it,
  /// so it isn't reported: what they trigger is, caused by them, in the execute step's run
  /// (docs/extensions/protocol/needs.md § "`trigger`: an instruction's event").
  func eventTriggered(_ event: String, _ data: JSONValue, in step: BuildStep) {
    guard !closed else { return }
    for listener in listeners where listener.step == step.number {
      guard case .event(event, _)? = listener.watcher?.kind else { continue }
      enqueueMoment(listener.key, data, cause: TriggerCause(by: [:], run: step.run))
    }
    drain()
  }

  /// A statement's process has started, and is held until this is done: its `WITH`'s `ON`s
  /// listen, and their watchers are armed, its `EXIT`s last, so what it wrote last is found
  /// before its end is.
  func attach(_ statement: AttachedStatement, contents: URL) {
    guard !closed else { return }
    let number = statement.step.number
    attached[number] = statement
    let armed = listeners.filter { $0.step == number && $0.watcher != nil }
    let exits = armed.filter { $0.watcher?.kind == .exit }
    for listener in armed.filter({ $0.watcher?.kind != .exit }) + exits {
      guard let watcher = listener.watcher else { continue }
      // Its work triggers it: nothing's watched.
      if case .event = watcher.kind { continue }
      let started = statement.isDetached ? statement.process : nil
      add(
        listener.key, watcher,
        owner: started.map { .process($0.pid) } ?? .step(number),
        contents: contents, own: statement.process,
        endsWith: statement.isDetached ? statement.process : nil, run: statement.step.run)
    }
  }

  func ending(of step: Int) -> StepEnding? { attached[step]?.ending }

  /// `STOP`, `FAIL` or `READY`, given to the statement whose `WITH` holds it. It does
  /// nothing once another has ended the statement, or once wrappa is ending its process for
  /// another reason (docs/wrapp/instructions/stop.md § "STOP").
  func give(
    _ command: OwnCommand, to step: Int?, at location: SourceLocation,
    resolve: (String) -> JSONValue?
  ) throws(Problem) {
    guard let step, var statement = attached[step], statement.ending == nil,
      let process = statement.process, !process.isBeingEnded()
    else { return }
    switch command {
    case .ready:
      watchers.heard(Self.readyKey(step), [:])
      return
    case .stop:
      statement.ending = .stoppedByOwn
    case .fail(let reason):
      let given = try reason.map { tagged throws(Problem) in
        try ReachedValues.evaluate(tagged, at: location, resolve: resolve)
      }
      statement.ending = .failedByOwn(
        FailedByOwn.reason(
          given.map { $0.stringValue ?? $0.jsonText }, file: location.file, line: location.line))
    }
    attached[step] = statement
    guard let started = statement.started else {
      watchers.heard(Self.endKey(step), [:])
      return
    }
    if case .failedByOwn(let reason)? = statement.ending {
      started.stopByOwn(succeeding: false)
      fail(SignalFailure(message: reason, step: statement.step))
    } else {
      // A process that did what it's for before it was ready is as ready as it'll be.
      started.stopByOwn(succeeding: true)
      watchers.heard(Self.readyKey(step), [:])
    }
  }
}
