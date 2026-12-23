import Foundation
import WrappaCoreInstructions

// How a download ended: its failure, and its report.

/// Every URL of a download failed (docs/swift-api.md § "Failing" - `download-failed`).
package struct DownloadFailed: Error, Sendable, CustomStringConvertible {
  package struct Failure: Sendable, Hashable {
    package var url: String
    package var reason: String
    /// Its reason as a handler is told it, where that's less: a checksum's mismatch
    /// without the hash found.
    package var answered: String?

    package init(url: String, reason: String, answered: String? = nil) {
      (self.url, self.reason, self.answered) = (url, reason, answered)
    }
  }

  package var failures: [Failure]

  package var description: String {
    "the download failed: "
      + failures.map { "\($0.url): \($0.reason)" }.joined(separator: "; ")
  }
}

extension DownloadFailed: AnsweredToHandler {
  package var forHandler: String {
    "the download failed: "
      + failures.map { "\($0.url): \($0.answered ?? $0.reason)" }.joined(separator: "; ")
  }
}

/// How a download ended, for its `download-finished`.
/// docs/formats/events.md § "The builder's events"
package struct DownloadReport: Sendable {
  package enum Outcome: String, Sendable {
    case succeeded, failed, cancelled
  }

  /// The URL that served it, or, when it failed, the last tried.
  package var url: String
  package var outcome: Outcome
  /// Its size in bytes, when it succeeded and is a file.
  package var size: Int64?
  package var duration: Double
  /// Whether it came from the download cache, or a provider.
  package var fromCache: Bool
  package var error: (any Error)?

  package init(
    url: String, outcome: Outcome, size: Int64? = nil, duration: Double, fromCache: Bool,
    error: (any Error)? = nil
  ) {
    self.url = url
    self.outcome = outcome
    self.size = size
    self.duration = duration
    self.fromCache = fromCache
    self.error = error
  }
}
