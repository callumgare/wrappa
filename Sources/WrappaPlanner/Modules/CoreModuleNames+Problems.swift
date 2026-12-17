import WrappaSyntax

extension CoreModuleNames {
  /// Why a bare name imports no core module: one this wrappa has that the program using
  /// wrappa doesn't include fails saying so; any other name fails saying there's no core
  /// module of that name, and how a module's file is written.
  ///
  /// docs/check-ids.md § "`unknown-module`"
  package static func notImported(_ name: String, at location: SourceLocation?) -> Problem {
    if all.contains(name.lowercased()) {
      return Problem(
        check: "unknown-module",
        message: "\(name) is a core module, and the program using wrappa doesn't include it",
        location: location)
    }
    return Problem(
      check: "unknown-module",
      message: "there's no core module \(name) (wrappa's are "
        + shipped.sorted().joined(separator: ", ") + "): a module's file is written ./\(name)",
      location: location)
  }
}
