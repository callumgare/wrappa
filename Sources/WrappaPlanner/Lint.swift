import Foundation
import WrappaSyntax

/// What `wrappa lint` found: its problems, its warnings, and the uses nothing could
/// check yet (docs/swift-api.md § "Checking and planning").
public struct LintReport: Sendable {
  /// The errors, by where they are.
  public var problems: [Problem]
  /// What's worth knowing but isn't wrong, by where it is.
  public var warnings: [Problem]
  /// The uses no handler could check without planning, or without what's still to come.
  public var unchecked: [UncheckedUse]

  public init(problems: [Problem] = [], warnings: [Problem] = [], unchecked: [UncheckedUse] = []) {
    self.problems = problems
    self.warnings = warnings
    self.unchecked = unchecked
  }

  /// Whether it found no error: warnings don't fail it.
  public var passed: Bool { problems.isEmpty }
}

extension Planner {
  /// Checks a Wrappfile: parses and binds all of it, every stage and branch, and then,
  /// when that found no error, plans its target, so a problem only a plan shows fails
  /// the check (docs/cli.md § "What it checks").
  package static func lint(_ request: PlanningRequest) async -> LintReport {
    let text: String
    do {
      text = try String(contentsOf: request.wrappfile, encoding: .utf8)
    } catch {
      return LintReport(problems: [
        Problem(
          check: "file-missing",
          message:
            "can't read \(request.wrappfile.path(percentEncoded: false)): \(error.localizedDescription)",
          location: nil)
      ])
    }
    var planning = Planning(request: request, lint: true)
    let program = await Program.load(request.wrappfile, text: text, request: request)
    planning.prepare(program)
    await planning.lintCodeUses()
    await planning.lintRunners()
    await planning.lintEditors()
    await planning.lintMountTypes()
    var report = LintReport(
      problems: planning.problems, warnings: planning.warnings,
      unchecked: planning.program.files.flatMap(\.bound.unchecked))
    if report.problems.isEmpty {
      do {
        let plan = try await planning.plan()
        report.warnings = plan.warnings
      } catch {
        report.problems = error.problems
        report.warnings = error.warnings
      }
    }
    report.unchecked += planning.unchecked
    report.problems = ordered(
      Planning.once(report.problems), root: request.wrappfile.lastPathComponent)
    report.warnings = ordered(
      Planning.once(report.warnings), root: request.wrappfile.lastPathComponent)
    return report
  }

  /// Problems by where they are, those with no place last, each place's in the order found.
  /// The built Wrappfile's first, then each module's, by its path.
  static func ordered(_ problems: [Problem], root: String = "") -> [Problem] {
    problems.enumerated().sorted { left, right in
      let (one, other) = (Place(left.element, root: root), Place(right.element, root: root))
      if one != other { return one < other }
      return left.offset < right.offset
    }.map(\.element)
  }
}

/// Where a problem is, for ordering: the built Wrappfile, then modules, then nowhere.
private struct Place: Comparable {
  var rank: Int
  var file: String
  var line: Int
  var column: Int

  init(_ problem: Problem, root: String) {
    guard let location = problem.location else {
      (rank, file, line, column) = (2, "", Int.max, Int.max)
      return
    }
    (rank, file) = (location.file == root ? 0 : 1, location.file)
    (line, column) = (location.line, location.column)
  }

  static func < (one: Place, other: Place) -> Bool {
    if one.rank != other.rank { return one.rank < other.rank }
    if one.file != other.file { return one.file < other.file }
    return (one.line, one.column) < (other.line, other.column)
  }
}
