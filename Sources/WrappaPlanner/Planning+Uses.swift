import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// The parts of planning an instruction's use that are about what it reaches beside its
// arguments: its mounts, the options it doesn't declare, and what an `APP` records.
extension Planning {
  /// A `MOUNT` written as an object after `=` is worked out, and its step's argument;
  /// each `stage://` source a mount clones from has its stage planned first, as an `ADD`'s
  /// is. Returns those sources, each as the plan names it; nil when one was reported.
  /// See docs/wrappfile/instructions.md § "MOUNT", docs/wrappfile/paths.md § "`stage://`".
  mutating func planMounts(_ keyword: String, _ planned: inout PlannedUse, node: Node) async
    -> [String: String]?
  {
    if keyword == "MOUNT", let assignment = node.assignment {
      guard
        let value = known(
          evaluate(assignment), schema: .any, slot: "MOUNT", at: assignment.location)
      else { return nil }
      planned.use.arguments = [value]
      planned.arguments = [assignment.location]
    }
    if keyword == "RUN" { warnRunMount(planned.use, at: node.location) }
    guard await resolveMountPaths(keyword, &planned, at: node.location) else { return nil }
    var stageSources: [String: String] = [:]
    for mount in mountSpecs(keyword, planned.use) {
      guard mount.kind == .bind, let source = mount.source, StagePath.split(source) != nil
      else { continue }
      guard let written = await stageSource(source, at: node.location) else { return nil }
      stageSources[source] = written
    }
    return stageSources
  }

  /// Options the instruction doesn't declare, each reported; true when there were any.
  mutating func reportForeign(_ keyword: String, _ foreign: [BoundOption]) -> Bool {
    // docs/wrappfile/instructions.md § "EDIT" - an option no editor in the stage takes is
    // an error. wrappa's own editors are declared on EDIT; a registered one's are planned
    // from M5, so with none registered, an option EDIT doesn't declare is no editor's.
    if keyword == "EDIT" && !editorRegistered && !foreign.isEmpty {
      for option in foreign {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "EDIT --\(option.name): no editor in the stage takes it",
            location: option.location))
      }
      return true
    }
    // docs/wrappfile/instructions.md § "RUN" - an option RUN doesn't have is its command
    // runner's; EDIT's are its editors'. Neither is planned until M3.
    if let option = foreign.first {
      problems.append(
        Problem(
          check: "not-yet-supported",
          message:
            "\(keyword) --\(option.name): a command runner's, editor's or signal's "
            + "options are planned from M3",
          location: option.location))
      return true
    }
    return false
  }

  /// Each value an `APP` gives replaces the last, but `--entitlement`, which adds up
  /// (docs/wrappfile/instructions.md § "APP").
  mutating func merge(_ record: AppRecord) {
    app.defaultID = record.defaultID ?? app.defaultID
    app.name = record.name ?? app.name
    if let icon = record.icon {
      app.icon = icon
      app.iconChecksum = record.iconChecksum
    }
    app.entitlements += record.entitlements
    // `--executable` and its `--store`s together, as one.
    if let executable = record.executable {
      app.executable = executable
      app.stores = record.stores
    }
  }
}

extension Planning {
  /// A `RUN`'s mounts with their paths resolved through registered schemes: a bind's
  /// source and a fetch's URL as read from, a target as a path in the app
  /// (docs/wrappfile/paths.md § "Where a path can have a scheme"). False when one fails,
  /// which is reported.
  mutating func resolveMountPaths(
    _ keyword: String, _ planned: inout PlannedUse, at location: SourceLocation
  ) async -> Bool {
    guard keyword == "RUN" else { return true }
    for (index, option) in planned.use.options.enumerated() where option.name == "mount" {
      guard let value = option.value, let spec = try? MountSpec.parse(value) else { continue }
      var changes: [String: String] = [:]
      if spec.kind == .bind, let source = spec.source {
        guard let resolved = await schemePath(source, use: .source, at: location) else {
          return false
        }
        if resolved != source { changes["source"] = resolved }
      }
      if spec.kind == .fetch, let url = spec.url {
        guard let resolved = await schemePath(url, use: .source, at: location) else { return false }
        if resolved != url { changes["url"] = resolved }
      }
      guard let target = await schemePath(spec.target, use: .app, at: location) else {
        return false
      }
      if target != spec.target { changes["target"] = target }
      guard !changes.isEmpty else { continue }
      planned.use.options[index].value = Self.mount(value, changing: changes)
    }
    return true
  }

  /// A mount as written, some of its settings given new values, in the form it was written.
  static func mount(_ value: JSONValue, changing changes: [String: String]) -> JSONValue {
    switch value {
    case .string(let word):
      return .string(
        word.split(separator: ",", omittingEmptySubsequences: false).map { part in
          guard let equals = part.firstIndex(of: "="),
            let changed = changes[String(part[..<equals])]
          else { return String(part) }
          return "\(part[..<equals])=\(changed)"
        }.joined(separator: ","))
    case .object(var fields):
      for (name, changed) in changes { fields[name] = .string(changed) }
      return .object(fields)
    default:
      return value
    }
  }
}
