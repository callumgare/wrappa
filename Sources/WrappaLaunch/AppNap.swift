import Foundation

/// Keeps App Nap off for as long as the launcher runs: a napped launcher behind the program
/// couldn't see it end, or quit when asked (docs/internals/launcher.md § "Activation and the Dock").
package protocol ActivityHolder: Sendable {
  /// Begins an activity that keeps the process from napping, and returns what ends it.
  func begin(_ options: ProcessInfo.ActivityOptions, reason: String) -> any NSObjectProtocol
  func end(_ activity: any NSObjectProtocol)
}

/// The process's own activities, through `ProcessInfo`.
package struct ProcessActivities: ActivityHolder {
  package init() {}

  package func begin(_ options: ProcessInfo.ActivityOptions, reason: String)
    -> any NSObjectProtocol
  {
    ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
  }

  package func end(_ activity: any NSObjectProtocol) {
    ProcessInfo.processInfo.endActivity(activity)
  }
}

extension ProcessInfo.ActivityOptions {
  /// What the launcher holds: user-initiated work, which App Nap leaves alone, that still
  /// lets the Mac sleep when it's idle, as the program may wait on the person for hours.
  package static let launch: ProcessInfo.ActivityOptions = .userInitiatedAllowingIdleSystemSleep
}
