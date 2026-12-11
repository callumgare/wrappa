import Darwin
import Foundation
import WrappaExtensionKit
import WrappaValues

/// Why a launch failed, or, for one that ended before any window appeared, what it ended
/// with: the fields `${error.…}` reads
/// (docs/wrappfile/value-expressions.md § "The failure a `TRY` reads").
package struct LaunchFailure: Error, Sendable, Equatable, CustomStringConvertible {
  /// What happened, for the error window and the log.
  package var message: String
  /// The step that failed, by where it's written; nil for one that isn't a step's.
  package var step: PlanLocation?
  /// The failed command's exit status (128 + n for a signal); nil for a failure that
  /// isn't a command's.
  package var exitCode: Int32?
  /// Its message as a handler is told it, when that's less: what it may not learn (a
  /// file's hash) left out.
  /// docs/extensions/extension-protocol.md § "`download`: getting a file"
  package var forHandler: String?

  package init(_ message: String, step: PlanLocation? = nil, exitCode: Int32? = nil) {
    self.message = message
    self.step = step
    self.exitCode = exitCode
  }

  package var description: String { message }
}

/// How a launch ended (docs/app-runtime.md § "When a launch ends").
package struct LaunchOutcome: Sendable, Equatable {
  /// The launcher's exit status.
  package var exitStatus: Int32
  /// What failed; nil for a launch that ended by itself, or was quit.
  package var failure: LaunchFailure?
  /// Whether the person quit it.
  package var wasQuit: Bool

  package init(exitStatus: Int32, failure: LaunchFailure? = nil, wasQuit: Bool = false) {
    self.exitStatus = exitStatus
    self.failure = failure
    self.wasQuit = wasQuit
  }
}

/// What a launch asks its UI to do: the loading window, handing a window the front, the
/// error window (docs/app-runtime.md § "The loading and error windows"). The launch's
/// logic calls it and never calls AppKit itself, so it runs in tests with a recording in
/// place of windows. The UI calls the session back to quit (`LaunchSession.quit`).
package protocol LaunchUI: Sendable {
  /// The loading window, shown at once.
  func showLoading() async
  /// A window of the launch appeared, owned by `owner`: the loading window closes, and
  /// the owner is handed the front if the app is still in front.
  func windowAppeared(owner: pid_t) async
  /// The error window, in the loading window's place, with what happened and the
  /// launch's log; returns once it's dismissed, true. It returns false, showing nothing,
  /// when the person quit before it could be shown: the launch is then a quit, as one
  /// that came a moment earlier would have been (docs/app-runtime.md § "Quitting").
  func showError(_ failure: LaunchFailure, log: URL?) async -> Bool
  /// The launch has ended, and the launcher is about to exit.
  func finished(_ outcome: LaunchOutcome) async
  /// What the loading window says the launch is waiting for, or that it no longer says
  /// (`nil`): only where a core module says so, for a wait on the person
  /// (docs/app-runtime.md § "The loading and error windows").
  func showWaiting(_ text: String?) async
}

extension LaunchUI {
  /// Shows nothing: for a UI that has no loading window.
  package func showWaiting(_ text: String?) async {}
}

/// A UI that shows nothing and records what it was asked, one JSON object a line, to a
/// file if it's given one: the launcher run headless, as wrappa's tests run it
/// (docs/implementation-notes.md § "Running the launcher headless"). An error is
/// dismissed at once.
package final class RecordingUI: LaunchUI, @unchecked Sendable {
  private let file: URL?
  private let lock = NSLock()
  private var lines: [JSONValue] = []

  package init(file: URL?) {
    self.file = file
  }

  /// What it was asked, in order.
  package var recorded: [JSONValue] { lock.withLock { lines } }

  package func showLoading() async {
    record(["kind": "loading-shown"])
  }

  package func windowAppeared(owner: pid_t) async {
    record(["kind": "window-appeared", "owner": .number(Double(owner))])
  }

  package func showError(_ failure: LaunchFailure, log: URL?) async -> Bool {
    record([
      "kind": "error-shown", "message": .string(failure.message),
      "log": log.map { .string($0.path(percentEncoded: false)) } ?? .null,
    ])
    return true
  }

  package func finished(_ outcome: LaunchOutcome) async {
    record(["kind": "finished", "exit-status": .number(Double(outcome.exitStatus))])
  }

  package func showWaiting(_ text: String?) async {
    record(["kind": "waiting", "text": text.map(JSONValue.string) ?? .null])
  }

  private func record(_ line: JSONValue) {
    lock.withLock {
      lines.append(line)
      guard let file else { return }
      let descriptor = open(file.path(percentEncoded: false), O_WRONLY | O_APPEND | O_CREAT, 0o644)
      guard descriptor >= 0 else { return }
      defer { close(descriptor) }
      let data = Array((line.jsonText + "\n").utf8)
      _ = data.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    }
  }
}
