import WrappaExtensionKit

/// A place in a `.wap` file, as the plan's JSON gives it (`at`): its file, its line and
/// column, both from 1. The planner's syntax tree has its own, which it maps to this, so
/// what the launcher links never carries the parser
/// (docs/building/planning.md § "Content and spans" - `at`).
package struct PlanLocation: Sendable, Hashable, CustomStringConvertible {
  package var file: String
  package var line: Int
  package var column: Int

  package init(file: String, line: Int, column: Int) {
    self.file = file
    self.line = line
    self.column = column
  }

  /// Reads the plan's `{"file", "line", "column"}`; a part that's missing is empty or 0.
  package init(json: JSONValue?) {
    file = json?["file"]?.stringValue ?? ""
    line = json?["line"]?.intValue ?? 0
    column = json?["column"]?.intValue ?? 0
  }

  /// `<file>:<line>`, as `${error.step}` gives it
  /// (docs/wrapp/value-expressions.md § "The failure a `TRY` reads").
  package var step: String { "\(file):\(line)" }

  package var description: String { "\(file):\(line):\(column)" }
}

/// A value that couldn't be worked out: the check that found it
/// (docs/cli.md § "Check ids"), a message, and where. Planning reports it as its own problem; a launch fails
/// the step that read it.
package struct ValueProblem: Error, Sendable, Hashable, CustomStringConvertible {
  package var check: String
  package var message: String
  package var at: PlanLocation

  package init(check: String, message: String, at: PlanLocation) {
    self.check = check
    self.message = message
    self.at = at
  }

  package var description: String { "\(at): \(message)" }
}

extension String {
  /// The word with `a` or `an` before it, for a message: `a list`, `an object`.
  package var withArticle: String {
    let vowel = first.map { "aeiou".contains($0.lowercased()) } ?? false
    return (vowel ? "an " : "a ") + self
  }
}
