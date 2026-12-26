import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A launch's `EDIT`s and the stores its `store://` paths name, planned (split from
// Planning+LaunchSignals.swift):
// - docs/wrapp/instructions/edit.md § "EDIT"
// - docs/wrapp/paths.md § "`store://`"
extension Planning {
  // MARK: EDIT

  /// `EDIT` in a launch: its target edited in one of the launch's stores, as the app is
  /// never written to once built. A target known when planned fails the plan unless it's
  /// a `store://` path: one in the app (`launch-writes-app`) or on the Mac
  /// (`launch-edit-outside-stores`); one known when reached is checked as it's reached
  /// (docs/wrapp/instructions/edit.md § "EDIT").
  mutating func launchEdit(_ node: BoundStatement) async -> PlannedStatement? {
    let syntax = node.syntax
    if let edited = await launchEditorEdit(node) { return edited }
    guard let options = launchOptions(node) else { return nil }
    var arguments: [JSONValue] = []
    for argument in node.arguments {
      guard let value = launchValue(argument.value, slot: argument.slot) else { return nil }
      arguments.append(value)
    }
    let names = Set(options.map(\.name))
    if names.contains("ini") && names.contains("plist") {
      problems.append(
        Problem(
          check: "two-editors",
          message: "EDIT uses one editor: --ini and --plist are two; give each its own EDIT",
          location: syntax.location))
      return nil
    }
    if !names.contains("ini") && !names.contains("plist") {
      problems.append(
        Problem(
          check: "missing-option", message: "EDIT needs an editor's option: --ini or --plist",
          location: syntax.location))
      return nil
    }
    if names.contains("keys-must-exist") && !names.contains("ini") {
      problems.append(
        Problem(
          check: "unknown-option", message: "--keys-must-exist is --ini's, not --plist's",
          location: syntax.location))
      return nil
    }
    guard var target = arguments.first else {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "EDIT needs its target: --\(names.contains("ini") ? "ini" : "plist") has no "
            + "default target", location: syntax.location))
      return nil
    }
    // docs/wrapp/paths.md § "Where a path can have a scheme" - its file is a path in
    // the app, which a registered scheme may resolve: when planned, or, read from a value
    // known only when reached, by the launcher.
    if let known = target["value"]?.stringValue, mayResolve(known, use: .app) {
      guard let resolved = await resolvedPath(known, use: .app, at: syntax.location) else {
        return nil
      }
      target = ["value": .string(resolved.path)]
      arguments[0] = target
    }
    var schemes: [PlannedPathScheme] = []
    if let reached = target["expression"] {
      guard markReachedStore(reached, at: syntax.location) else { return nil }
      schemes = launchPathSchemes()
    }
    if let known = target["value"]?.stringValue,
      !checkLaunchEditTarget(known, names: names, at: syntax.location)
    {
      return nil
    }
    var step = launchNodeShell(node, "EDIT")
    step.options = options
    step.arguments = arguments
    if !schemes.isEmpty {
      step.launchFields["path-schemes"] = .array(schemes.map(\.json))
      step.launchHandlers = schemes.compactMap(\.handler)
    }
    return step
  }

  /// An `EDIT` target known when planned: a `store://` path in one of the launch's stores,
  /// never one in the app or elsewhere on the Mac, nor a pattern `--create` can't make.
  /// False when it isn't, which was reported.
  mutating func checkLaunchEditTarget(
    _ known: String, names: Set<String>, at location: SourceLocation
  ) -> Bool {
    if let (store, path) = StorePath.split(known) {
      guard markLaunchStore(store, at: location) else { return false }
      guard StorePath.normalize(path) != nil else {
        problems.append(
          Problem(
            check: "launch-edit-outside-stores",
            message: "EDIT \(known): it leaves its store's folder, and at launch, EDIT edits a "
              + "file in one of the launch's stores", location: location))
        return false
      }
    } else if known.hasPrefix("/") {
      problems.append(
        Problem(
          check: "launch-edit-outside-stores",
          message: "EDIT \(known): at launch, EDIT edits a file in one of the launch's stores, "
            + "and a path on the Mac known when the app is built can't be in one: write "
            + "${store.<name>}/… or store://<name>/…", location: location))
      return false
    } else {
      problems.append(
        Problem(
          check: "launch-writes-app",
          message: "EDIT \(known): it's in the app, which is never written to once built: at "
            + "launch, EDIT edits a file in one of the launch's stores (${store.<name>}/…), "
            + "seeded from the app's by a step", location: location))
      return false
    }
    if names.contains("ini") && names.contains("create") && Edit.isGlob(known) {
      problems.append(
        Problem(
          check: "create-with-glob",
          message: "--create makes one file, and \(known) is a pattern: there's no one file to "
            + "make", location: location))
      return false
    }
    return true
  }

  /// A `store://` path in a launch worked out only when reached: the store written at its
  /// start is made the launch's, as one known when planned is. Its store's name never
  /// comes from a value (`store://${…}/…`), which is reported: a store is a handle, known
  /// when planned. One whose whole path is a value (`${state.file}`) names no store the
  /// plan can see, and works only with a store the launch has for another reason
  /// (docs/wrapp/paths.md § "`store://`").
  mutating func markReachedStore(_ given: JSONValue, at location: SourceLocation) -> Bool {
    // A param's value is the expression given it.
    let expression = given["given"] ?? given
    guard let first = expression["text"]?.arrayValue?.first?.stringValue,
      first.hasPrefix("store://")
    else { return true }
    guard let (store, _) = StorePath.split(first), first.dropFirst("store://".count).contains("/")
    else {
      problems.append(
        Problem(
          check: "known-when-reached",
          message: "\(first)…: a store:// path's store is named as written, known when planned, "
            + "never by a value: write store://<name>/… or ${store.<name>}/…",
          location: location))
      return false
    }
    return markLaunchStore(store, at: location)
  }

  /// A store a launch names by a `store://` path: recorded as used, and as the launch's,
  /// so it's made, checked and locked before the first step (docs/wrapp/paths.md
  /// § "`store://`"). False when it isn't declared, which was reported.
  mutating func markLaunchStore(_ written: String, at location: SourceLocation) -> Bool {
    guard let (store, _) = resolveStore(written, at: location) else { return false }
    if let folder = store.folder, store.lockKnown {
      stores.used[folder, default: []].insert(scope.readPrefix + written)
      stores.readByLaunch.insert(folder)
    }
    return true
  }
}
