import Foundation
import Wrappa

/// The terminal's colours for the table: Wrapp's parts as a code editor colours them, and
/// whether to colour at all.
enum Styled {
  /// The terminal's colour for a part of Wrapp, from its 16, so it follows the
  /// terminal's theme; nil for one left as it is
  /// (docs/language-support.md § "What's highlighted").
  static func code(_ scope: HighlightScope) -> String? {
    switch scope {
    case .instruction, .control, .asKeyword: "1;34"
    case .namespace, .option, .valueNamespace, .property: "36"
    case .declaredName, .number, .constant, .escape: "33"
    case .string: "32"
    case .assignment, .operator, .interpolationBegin, .interpolationEnd: "35"
    case .comment, .lineContinuation: "90"
    case .invalid: "31"
    case .name, .shellCommand: nil
    }
  }

  /// Whether `pretty` colours: not when `NO_COLOR` is set and not empty, or `TERM` is `dumb`
  /// (docs/cli/build.md § "Colour in the table").
  static func enabled(_ environment: [String: String] = ProcessInfo.processInfo.environment)
    -> Bool
  {
    (environment["NO_COLOR"] ?? "").isEmpty && environment["TERM"] != "dumb"
  }
}
