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
  /// Checks a `.wap` file: parses and binds all of it, every stage and branch, and then,
  /// when that found no error, plans its target, so a problem only a plan shows fails
  /// the check; and the values and files of every branch, planned or not (docs/cli/lint.md § "What it checks"). A file whose top level builds nothing,
  /// given no target, isn't planned: it may be a module, which only a `USE` builds.
  package static func lint(_ request: PlanningRequest) async -> LintReport {
    let text: String
    switch request.readFile() {
    case .success(let read): text = read
    case .failure(let problem): return LintReport(problems: [problem])
    }
    var planning = Planning(request: request, lint: true)
    let program = await Program.load(request.file, text: text, request: request)
    planning.prepare(program)
    await planning.lintCodeUses()
    await planning.lintRunners()
    await planning.lintEditors()
    await planning.lintMountTypes()
    planning.lintTriggers()
    var report = LintReport(
      problems: planning.problems, warnings: planning.warnings,
      unchecked: planning.program.files.flatMap(\.bound.unchecked))
    // docs/cli/lint.md § "What it checks" - a file whose top level builds nothing, given no
    // --target, is checked but not planned, as a module is.
    let planned =
      request.target != nil
      || planning.program.files.first.map { Planning.buildsSomething($0.bound.nodes) } ?? false
    if report.problems.isEmpty && planned {
      do {
        let plan = try await planning.plan()
        report.warnings = plan.warnings
      } catch {
        report.problems = error.problems
        report.warnings = error.warnings
      }
    }
    // After planning, which finds what the inputs allow too; what both find is said once.
    planning.problems = []
    await planning.lintWholeFile()
    report.problems += planning.problems
    report.unchecked += planning.unchecked
    // docs/cli/lint.md § "What it checks" - lint alone warns about a file not named `.wap`.
    let name = request.file.lastPathComponent
    if !name.lowercased().hasSuffix(".wap") {
      report.warnings.append(
        Problem(check: "not-a-wap-file", message: "\(name) doesn't end in .wap", location: nil))
    }
    report.problems = ordered(
      Planning.once(report.problems), root: request.file.lastPathComponent)
    report.warnings = ordered(
      Planning.once(report.warnings), root: request.file.lastPathComponent)
    return report
  }

  /// Problems by where they are, those with no place last, each place's in the order found.
  /// The built `.wap` file's first, then each module's, by its path.
  static func ordered(_ problems: [Problem], root: String = "") -> [Problem] {
    problems.enumerated().sorted { left, right in
      let (one, other) = (Place(left.element, root: root), Place(right.element, root: root))
      if one != other { return one < other }
      return left.offset < right.offset
    }.map(\.element)
  }
}

/// Where a problem is, for ordering: the built `.wap` file, then modules, then nowhere.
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

extension Planner {
  /// The syntax's problems and warnings alone, as `lint` reports them: the text parsed,
  /// with the custom instructions it registers itself, and nothing else read
  /// (docs/swift-api.md § "Highlighting").
  package static func lintSyntax(_ text: String, file: String) -> LintReport {
    let tree = Highlighter.parse(text, file: file, as: .file)
    return LintReport(
      problems: tree.problems.map(Problem.init), warnings: tree.warnings.map(Problem.init))
  }
}
