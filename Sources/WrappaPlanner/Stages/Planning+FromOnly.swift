import WrappaSyntax

// What a top-level statement that takes effect with a target may not use: a name only the
// top level's `FROM` gave it, as `FROM` is skipped with a target. The scope check finds the
// values read so; the planner finds the signals, stores, locks and handles named so, which
// it resolves (docs/wrapp/instructions/from.md § "FROM" - whether or not a target is given).
extension Planning {
  /// The names a node may not use where it's planned: at the built file's own top level,
  /// what `FROM` passed on, but for a step; in a body all of whose steps run with a target
  /// (a top-level `ON BUILD END`'s, `LAUNCH`'s), what was set for it; elsewhere none.
  func fromOnly(for node: BoundStatement) -> [String: DeclID] {
    if topFrom.restrictAll { return scope.fromOnly }
    guard atTopLevel else { return [:] }
    guard expansion.via.isEmpty else { return scope.fromOnly }
    return Self.readsAsStep(node) ? [:] : topFrom.passedIDs
  }

  /// Runs `body` with every name `FROM` passed on restricted, for a body whose steps run
  /// with a target too, written at the built file's own top level.
  mutating func restrictingThroughFrom<T>(
    _ restricted: Bool, _ body: (inout Planning) async -> T
  ) async -> T {
    let saved = (scope.fromOnly, topFrom.restrictAll)
    if restricted {
      scope.fromOnly = topFrom.passedIDs
      topFrom.restrictAll = true
    }
    let result = await body(&self)
    (scope.fromOnly, topFrom.restrictAll) = saved
    return result
  }

  /// A signal, store, lock or variable named by its key that stands for what only the top
  /// level's `FROM` gave it, named by a statement that takes effect with a target: reported.
  /// It's the declaration that's restricted: a module's own, or a body's, of the same name
  /// isn't.
  mutating func checkThroughFrom(_ key: String, at location: SourceLocation) {
    do { try scope.checkThroughFrom(key, at: location) } catch { problems.append(error) }
  }

  /// The declaration a name written bare stands for here (`saves`, `wine::prefix`), checked
  /// as `checkThroughFrom` checks it; nil when there's none, for the caller to report.
  mutating func checkedDeclaration(
    _ written: String, _ namespace: String, at location: SourceLocation
  ) -> DeclID? {
    let parts = written.components(separatedBy: "::")
    let modules = Array(parts.dropLast())
    guard let id = scope.declaration(modules, namespace, parts.last!) else { return nil }
    checkThroughFrom(NameKey.value(modules, namespace, parts.last!), at: location)
    return id
  }
}
