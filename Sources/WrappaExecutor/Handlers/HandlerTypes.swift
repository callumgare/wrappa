import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// How a handler's process ended.
package enum HandlerExit: Sendable, Hashable, CustomStringConvertible {
  case exited(Int32)
  case signalled(Int32)

  package var description: String {
    switch self {
    case .exited(let status): "status \(status)"
    case .signalled(let signal): "signal \(signal)"
    }
  }
}

/// The sandbox a handler's process runs in. Asking it, the planning sandbox: what its
/// implementation gives it to read, its own temporary folder to write, no network
/// (docs/extensions/protocol/needs.md § "The planning sandbox").
package enum HandlerSandbox: Sendable, Hashable {
  case planning
  /// An execute step's, made from its needs: its process's own temporary folder is
  /// written as well.
  /// docs/extensions/executable-handlers.md § "What it may reach"
  case step(SandboxProfile)
}

/// The request a handler couldn't be sent, as it had exited or closed its end: it's
/// sent to another process, as one that exits between requests fails nothing
/// (docs/extensions/protocol/messages.md § "Processes").
package struct HandlerNotRunning: Error, Sendable {}

/// A handler's response, and the last lines it had written when it came, for a failure
/// to show.
package struct HandlerAnswer: Sendable {
  package var response: JSONValue
  package var lastLines: [String]
  /// The actions of the handler's own requests whose responses weren't yet written when
  /// this answer was read, in the order they came: decided then, under the lock, so it
  /// doesn't depend on how soon they're answered after
  /// (docs/extensions/protocol/needs.md § "The handler's requests").
  package var unansweredWhenRead: [String] = []

  package init(response: JSONValue, lastLines: [String], unansweredWhenRead: [String] = []) {
    self.response = response
    self.lastLines = lastLines
    self.unansweredWhenRead = unansweredWhenRead
  }

  /// The response's `error`, if it refuses or fails the request.
  package var error: String? {
    guard let error = response["error"] else { return nil }
    return error.stringValue ?? error.jsonText
  }
}

extension CoreHandlerSession {
  /// A step's `HOME` and `TMPDIR` are its temporary folder, as a program handler's are: the
  /// sandbox lets it write to no other. At launch the environment is as given.
  ///
  /// docs/isolation.md § "RUN's sandbox"
  static func environment(
    _ given: [String: String], sandbox: HandlerSandbox?, temporary: URL
  ) -> [String: String] {
    guard case .step? = sandbox else { return given }
    let folder = HostPath.normalized(temporary.path(percentEncoded: false))
    return ["HOME": folder, "TMPDIR": folder].merging(given) { $1 }
  }
}
