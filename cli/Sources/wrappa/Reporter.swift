import ArgumentParser
import Foundation

/// How `wrappa build` shows its progress, on stderr: its `--reporter`
/// (docs/cli/build.md § "Reporters").
enum Reporter: String, ExpressibleByArgument, CaseIterable {
  case auto, pretty, plain, json, none

  /// The reporter to print with: `auto` is `pretty` on a terminal whose `TERM` isn't
  /// `dumb`, and `plain` anywhere else (docs/cli/build.md § "Reporters").
  func resolved(stderrIsTerminal: Bool, term: String?) -> Reporter {
    guard self == .auto else { return self }
    return stderrIsTerminal && term != "dumb" ? .pretty : .plain
  }

  /// Whether the build is asked for its steps' output: only a reporter that shows it.
  var showsOutput: Bool { self != .none }

  /// Whether it draws the table, which shows a build's failure itself: `pretty` and
  /// `plain` (docs/cli/build.md § "Failures in the table").
  var drawsTable: Bool { self == .pretty || self == .plain || self == .auto }
}

/// Writes text to stderr.
@Sendable func writeToStandardError(_ text: String) {
  FileHandle.standardError.write(Data(text.utf8))
}
