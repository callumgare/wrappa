import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A step's mount of a registered type: which of its mounts it is, in the order written,
/// and its type's handling.
struct TypeMount {
  var index: Int
  var handling: PlannedHandling
}

// A mount of a registered type, planned: found by its name where it's written, its
// settings checked against its type's signature, then described, its place and remove
// steps and what they write under its step's `handled-by`.
// - docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE"
// - docs/extensions/protocol/actions.md § "Mount types"
extension Planning {
  /// wrappa's own mount types' names.
  static let ownMountTypeNames: Set<String> = ["store", "bind", "fetch"]

  /// Each mount a `RUN`'s `--mount`s or a `MOUNT` writes, its settings as written, with
  /// what says its type (a `--mount`'s whole value, a `MOUNT`'s argument); nil settings
  /// for one that can't be read so, left to wrappa's own types' reading.
  mutating func writtenMounts(
    _ node: BoundStatement, _ keyword: String, _ reading: MountReading
  ) -> [(value: BoundValue, written: WrittenMount?)] {
    switch keyword {
    case "RUN":
      return node.options.filter { $0.declared && $0.name == "mount" }.compactMap(\.value)
        .map { ($0, writtenMount($0, reading)) }
    case "MOUNT":
      guard let type = node.arguments.first?.value else { return [] }
      var known: JSONValue?
      if case .literal(let literal) = type {
        known = literal
      } else if reading != .lint, case .value(let value) = evaluated(type) {
        known = value
      }
      guard let known else { return [(type, nil)] }
      let settings = node.options.map { option in
        (name: option.name, value: option.value.map(MountSettingValue.written) ?? .bare)
      }
      return [(type, WrittenMount(settings: [("type", .value(known))] + settings))]
    default:
      return []
    }
  }

  /// A `--mount`'s settings as written; nil for one that can't be read so, left to wrappa's
  /// own types' reading.
  private mutating func writtenMount(_ value: BoundValue, _ reading: MountReading) -> WrittenMount?
  {
    let worked: JSONValue?
    switch value {
    case .word(let word): return WrittenMount.split(word)
    case .literal(let literal): worked = literal
    case .expression:
      if reading == .lint {
        worked = Self.lintValue(value)
      } else if case .value(let known) = evaluated(value) {
        worked = known
      } else {
        worked = nil
      }
    }
    switch worked {
    case .string(let text)?:
      return WrittenMount.split(
        Word(pieces: [.text(text)], text: text, location: .init(file: "", line: 0, column: 0)))
    case .object(let fields)?: return WrittenMount.fields(fields)
    default: return nil
    }
  }

  /// Each of a step's mounts of a registered type, planned; nil when one fails, which is
  /// reported. A type no registration here has is `wrong-kind`.
  /// `statement` is the instruction whose use they last as long as: a `MOUNT` in a `RUN`'s
  /// `WITH` is the `RUN`'s.
  mutating func planTypeMounts(
    _ keyword: String, _ node: BoundStatement, of statement: String? = nil
  ) async -> [TypeMount]? {
    var found: [TypeMount] = []
    let reading: MountReading = flow.inLaunch ? .launch : .plan
    for (index, mount) in writtenMounts(node, keyword, reading).enumerated() {
      guard let written = mount.written, let type = written.type,
        !Self.ownMountTypeNames.contains(type)
      else { continue }
      guard
        let handling = await planTypeMount(
          written, type: type, keyword: statement ?? keyword, asName: node.syntax.asName?.literal,
          at: node.syntax.location)
      else { return nil }
      found.append(TypeMount(index: index, handling: handling))
    }
    return found
  }

  /// The registration and signature of a mount's type, checked where it's used; nil when
  /// there's none, or it can't be used here, which is reported.
  mutating func usableMountType(_ type: String, at location: SourceLocation) -> (
    Registration, HandlerImplementation, MountTypeSignature
  )? {
    guard let registration = mountTypeRegistration(type) else {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "\(type) isn't a mount type registered where the mount is: wrappa's "
            + "own are store, bind and fetch, and a module's is written through its name "
            + "(<module>::<type>)", location: location))
      return nil
    }
    switch registration.signed {
    case .mountType(let implementation, let signature)?:
      let here: Use = flow.inLaunch ? .launch : .build
      guard signature.usedIn.contains(here) else {
        problems.append(
          Problem(
            check: "wrong-context",
            message: "the mount type \(type) is used in "
              + signature.usedIn.map(\.rawValue).sorted().joined(separator: " and ")
              + ", not in a \(here.rawValue): its handler (\(registration.by)) says so",
            location: location))
        return nil
      }
      return (registration, implementation, signature)
    case .unsigned(_, let problem)?:
      problems.append(
        Problem(check: problem.check, message: problem.message, location: location))
      return nil
    default:
      return nil
    }
  }

  /// One mount of a registered type: its settings checked, then described; its writes
  /// checked (a path that leaves the app, or any at launch, is refused).
  private mutating func planTypeMount(
    _ written: WrittenMount, type: String, keyword: String, asName: String?,
    at location: SourceLocation
  ) async -> PlannedHandling? {
    guard let (registration, implementation, signature) = usableMountType(type, at: location)
    else { return nil }
    guard
      let checked = checkMountSettings(
        written, type: type, signature: signature, folder: folder, at: location,
        reading: flow.inLaunch ? .launch : .plan)
    else { return nil }
    let name = registration.name ?? type
    var handling = PlannedHandling(
      point: .mountType, by: registration.by, handler: nil, steps: [])
    handling.typeName = name
    handling.replacesTarget = signature.replacesTarget
    handling.mountName = keyword == "MOUNT" ? asName : nil
    handling.mountTarget = checked.settings["target"]?.stringValue
    // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a type used in a
    // launch has its target outside the app: one that's a path in the app by its kind
    // fails the plan; one known only when reached is checked by the launcher.
    if flow.inLaunch, let schema = signature.settings["target"] {
      if (schema.items ?? schema).meaning == .appRelativePath {
        problems.append(
          Problem(
            check: "launch-writes-app",
            message: "mount type \(type): its target is a path in the app, which a launch never "
              + "changes: a mount in a launch has its target outside the app",
            location: location))
        return nil
      }
      if let source = checked.settings["target"]?["unknown"]?.stringValue {
        handling.mountTargetReached = checked.unknowns[source]
      }
    }
    // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a setting whose
    // value is a store:// path is a store the step reaches, in its key as a store mount's
    // is: its identity, and what it holds unless rebuild-on-contents-change=false.
    if !flow.inLaunch {
      handling.rebuildOnContentsChange = checked.rebuild ?? true
      for value in checked.settings.values.flatMap({ $0.arrayValue ?? [$0] }) {
        guard let path = value.stringValue, let (name, _) = StorePath.split(path) else {
          continue
        }
        guard let store = buildStore(name, at: location) else { return nil }
        if handling.stores[name] == nil { handling.settingStores.append(name) }
        handling.stores[name] = store
      }
    }
    // In lint, its type was asked by lint's own walk; a launch's use is asked in the plan
    // phase too, with the module's states, for what only they show
    // (docs/cli/lint.md § "What it checks").
    guard !scope.lint || flow.inLaunch else { return handling }
    let useName = "mount type \(type) (mounted by \(registration.by))"
    guard
      let answer = await ask(
        implementation, provider: .mountType, action: "describe", phase: .plan, name: name,
        properties: [
          "settings": .object(checked.settings),
          "context": .object(runnerContext(registration)),
        ], useName: useName, at: location)
    else { return nil }
    // docs/extensions/protocol/actions.md § "The actions" - a mount type's warnings.
    handlerWarnings(answer, implementation: implementation, useName: useName, at: location)
    guard case .array(let place)? = answer["place"], case .array(let remove)? = answer["remove"]
    else {
      refuse(useName, "its handler answered with no place and remove steps", at: location)
      return nil
    }
    let handler = Self.plannedHandler(implementation)
    var values = CodeUseValues()
    values.unknowns = checked.unknowns
    guard
      let placed = await plannedHandlerAnswer(
        place, keyword: keyword, provider: .mountType, name: name, registration: registration,
        handler: handler, values: &values, useName: useName, at: location),
      let removed = await plannedHandlerAnswer(
        remove, keyword: keyword, provider: .mountType, name: name, registration: registration,
        handler: handler, values: &values, useName: useName, at: location),
      let writes = checkedWrites(answer["writes"], useName: useName, at: location)
    else { return nil }
    handling.handler = handler
    handling.place = placed
    handling.remove = removed
    handling.writes = writes
    // A RUN's mount is removed in its step, beside what was alive as it was placed, so
    // this answer is its removal's; a MOUNT's is described again where it's removed.
    if keyword == "MOUNT" {
      keepRemoval(
        MountRemoval(
          implementation: implementation, registration: registration, name: name,
          settings: checked.settings, useName: useName))
    }
    return Self.lifted(handling)
  }

  /// What a type's steps write, each a path in the app; at launch, none.
  private mutating func checkedWrites(
    _ answered: JSONValue?, useName: String, at location: SourceLocation
  ) -> [String]? {
    let written = (answered?.arrayValue ?? []).map { $0.stringValue ?? $0.jsonText }
    if flow.inLaunch, !written.isEmpty {
      refuse(
        useName,
        "its steps write \(written.joined(separator: ", ")) in the app, which a launch never "
          + "changes: a mount in a launch writes outside the app", at: location)
      return nil
    }
    var writes: [String] = []
    for path in written {
      guard let normal = try? AppPath.normalize(path) else {
        refuse(useName, "its steps write \(path), which leaves the app", at: location)
        return nil
      }
      writes.append(normal)
    }
    return writes
  }

  /// Two mounts in place at once writing one path, or one inside another's, fail the plan
  /// (`mounts-collide`): each of `writes` the paths one of a step's mounts writes, beside
  /// what's in place already. False when they collide, which is reported.
  mutating func checkMountsCollide(_ writes: [[String]], at location: SourceLocation) -> Bool {
    let inPlace = processes.alive.filter { $0.kind == .mount }.map(\.writes)
    for (index, mine) in writes.enumerated() {
      for theirs in inPlace + writes.prefix(index) {
        for one in mine {
          for two in theirs where Self.overlaps(one, two) {
            problems.append(
              Problem(
                check: "mounts-collide",
                message: "two mounts in place at once both write "
                  + "\(one.count >= two.count ? one : two): \(two) and \(one)",
                location: location))
            return false
          }
        }
      }
    }
    return true
  }

  /// Whether two paths in the app are one, or one is inside the other.
  static func overlaps(_ one: String, _ two: String) -> Bool {
    let first = one.hasSuffix("/") ? String(one.dropLast()) : one
    let second = two.hasSuffix("/") ? String(two.dropLast()) : two
    return first == second || first.hasPrefix(second + "/") || second.hasPrefix(first + "/")
  }

  /// What one of wrappa's own mounts writes: its target, in full.
  static func ownWrites(_ spec: MountSpec) -> [String] {
    (try? AppPath.normalize(spec.target)).map { [$0] } ?? []
  }
}
