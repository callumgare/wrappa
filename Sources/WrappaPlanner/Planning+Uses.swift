import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// The parts of planning an instruction's use that are about what it reaches beside its
// arguments: its mounts, the options it doesn't declare, and what an `APP` records.
extension Planning {
  /// A step's mounts, their paths resolved, and each `stage://` source one clones from
  /// having its stage planned first, as an `ADD`'s is. Returns those sources, each as the plan names it; nil when one was reported.
  /// See docs/wrapp/instructions/mount.md § "MOUNT", docs/wrapp/paths.md § "`stage://`".
  mutating func planMounts(_ keyword: String, _ planned: inout PlannedUse, node: Node) async
    -> [String: String]?
  {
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
    // docs/wrapp/instructions/edit.md § "EDIT" - an option no editor in the stage takes is
    // an error; a registered editor's are planned before this.
    if keyword == "EDIT" && !foreign.isEmpty {
      for option in foreign {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "EDIT --\(option.name): no editor in the stage takes it",
            location: option.location))
      }
      return true
    }
    // docs/extensions/extension-points.md § "Its options" - an option RUN or START doesn't
    // have is the runner's that runs its command; given to a command no runner runs
    // itself, it fails the plan.
    for option in foreign {
      problems.append(
        Problem(
          check: "unknown-option",
          message:
            "\(keyword) --\(option.name): \(keyword) has no such option, and no command "
            + "runner runs this command to take it",
          location: option.location))
    }
    return !foreign.isEmpty
  }

  /// An icon on the Mac is read when it's planned; one in the app, when it's built
  /// (docs/wrapp/instructions/app.md § "APP").
  mutating func warnUnlessIcns(_ icon: String, at location: SourceLocation?) {
    guard icon.hasPrefix("/"),
      let message = IconFile.warning(for: URL(fileURLWithPath: icon), named: icon)
    else { return }
    warnings.append(Problem(check: "icon-not-icns", message: message, location: location))
  }

  /// Each value an `APP` gives replaces the last, but `--entitlement`, which adds up
  /// (docs/wrapp/instructions/app.md § "APP").
  mutating func merge(_ record: AppRecord, at location: SourceLocation? = nil) {
    app.defaultID = record.defaultID ?? app.defaultID
    app.name = record.name ?? app.name
    if let icon = record.icon {
      app.icon = icon
      app.iconChecksum = record.iconChecksum
      if let location, request.icon == nil { warnUnlessIcns(icon, at: location) }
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
  /// A step's mounts with their paths resolved through registered schemes: a bind's
  /// source and a fetch's URL as read from, a target as a path in the app
  /// (docs/wrapp/paths.md § "Where a path can have a scheme"). False when one fails,
  /// which is reported.
  mutating func resolveMountPaths(
    _ keyword: String, _ planned: inout PlannedUse, at location: SourceLocation
  ) async -> Bool {
    if keyword == "MOUNT", let spec = try? MountSpec.parse(planned.use.mount) {
      guard let changes = await resolvedPaths(of: spec, at: location) else { return false }
      for (index, option) in planned.use.options.enumerated() {
        if let changed = changes[option.name] {
          planned.use.options[index].value = .string(changed)
        }
      }
    }
    guard keyword == "RUN" else { return true }
    for (index, option) in planned.use.options.enumerated() where option.name == "mount" {
      guard let value = option.value, let spec = try? MountSpec.parse(value) else { continue }
      guard let changes = await resolvedPaths(of: spec, at: location) else { return false }
      guard !changes.isEmpty else { continue }
      planned.use.options[index].value = Self.mount(value, changing: changes)
    }
    return true
  }

  /// The settings a mount's paths resolve to something else in, by name; nil when one
  /// fails, which is reported.
  private mutating func resolvedPaths(of spec: MountSpec, at location: SourceLocation) async
    -> [String: String]?
  {
    var changes: [String: String] = [:]
    if spec.kind == .bind, let source = spec.source {
      let downloads = flow.handlings.count
      guard let resolved = await schemePath(source, use: .source, at: location) else { return nil }
      guard flow.handlings.count == downloads else {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "a bind mount of \(source), which its scheme downloads: a download is "
              + "mounted with a fetch mount", location: location))
        return nil
      }
      if resolved != source { changes["source"] = resolved }
    }
    if spec.kind == .fetch, let url = spec.url {
      guard let resolved = await schemePath(url, use: .source, at: location) else { return nil }
      if resolved != url { changes["url"] = resolved }
    }
    guard let target = await schemePath(spec.target, use: .app, at: location) else { return nil }
    if target != spec.target { changes["target"] = target }
    return changes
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
