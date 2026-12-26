import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A mount type as lint sees it: registered above a mount in its file, or in a module the
/// file imports above it, by the name a mount there writes.
struct LintMountType {
  var written: String
  var by: String
  var name: String
  var signed: HandlerRegistration?
}

// `wrappa lint` checks each mount of a registered type against its signature, and asks
// its type `describe` in the `lint` phase, in stages it can't plan and branches a plan
// wouldn't take (docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE",
// docs/extensions/protocol/actions.md § "The `lint` phase").
extension Planning {
  /// Checks and asks about each well-formed mount of a registered type, in every file.
  mutating func lintMountTypes() async {
    for index in program.files.indices {
      var types: [LintMountType] = []
      await lintMountTypes(
        program.files[index].bound.nodes, file: index, LintPlace(), types: &types, depth: 0)
    }
  }

  private mutating func lintMountTypes(
    _ nodes: [BoundStatement], file: Int, _ place: LintPlace, types: inout [LintMountType],
    depth: Int
  ) async {
    guard depth <= Binder.deepest else { return }
    for written in nodes {
      let node = written.returned.map { madeNode(written, $0) } ?? written
      var inner = place
      guard case .keyword(let keyword) = node.meaning else { continue }
      switch keyword.name {
      case "REGISTER MOUNT-TYPE":
        if let type = lintMountType(node.syntax, file: file, prefix: "") { types.append(type) }
        continue
      case "USE":
        if let module = program.files[file].imports[node.syntax.location] {
          let name = Program.isDirect(node.syntax) ? nil : Program.moduleName(of: node.syntax)
          types += moduleMountTypes(module, prefix: name.map { $0 + "::" } ?? "")
        }
        continue
      case "RUN", "MOUNT":
        if node.isWellFormed {
          for mount in writtenMounts(node, keyword.name, .lint) {
            await lintMount(mount.written, node: node, file: file, place, types: types)
          }
          for attached in Self.withMounts(of: node) {
            for mount in writtenMounts(attached, "MOUNT", .lint) {
              await lintMount(mount.written, node: attached, file: file, place, types: types)
            }
          }
        }
        continue
      case _ where keyword.words[0] == "REGISTER":
        // Where its body is used, a build or a launch, isn't known: a module's mount type is
        // asked where the body is planned.
        lintOwnMounts(node.body ?? [], depth: depth + 1)
        continue
      default:
        inner = innerPlace(node, keyword.name, file: file, place)
      }
      for body in [node.body ?? []] + node.branches {
        var scoped = types
        await lintMountTypes(body, file: file, inner, types: &scoped, depth: depth + 1)
      }
    }
  }

  /// Checks the mounts of wrappa's own types in a `REGISTER`'s body.
  private mutating func lintOwnMounts(_ nodes: [BoundStatement], depth: Int) {
    guard depth <= Binder.deepest else { return }
    for written in nodes {
      let node = written.returned.map { madeNode(written, $0) } ?? written
      if case .keyword(let keyword) = node.meaning, node.isWellFormed {
        for mount in writtenMounts(node, keyword.name, .lint) {
          if let written = mount.written { lintOwnMount(written, at: node.syntax.location) }
        }
      }
      for body in [node.body ?? []] + node.branches { lintOwnMounts(body, depth: depth + 1) }
    }
  }

  /// Checks one mount, when it's of one of wrappa's own types; whether it is.
  @discardableResult
  private mutating func lintOwnMount(_ written: WrittenMount, at location: SourceLocation) -> Bool {
    // One with no type at all is wrong as one of wrappa's own is.
    let hasNone = !written.settings.contains { $0.name == "type" }
    guard hasNone || written.type.map(Self.ownMountTypeNames.contains) == true else {
      return false
    }
    if let problem = ownMountProblem(written) {
      problems.append(Problem(check: problem.check, message: problem.message, location: location))
    }
    return true
  }

  /// Where a block's body is: a STAGE's stage, or a LAUNCH's launch.
  private func innerPlace(
    _ node: BoundStatement, _ keyword: String, file: Int, _ place: LintPlace
  ) -> LintPlace {
    var inner = place
    if keyword == "STAGE", let name = node.syntax.firstPlainWord?.literal {
      inner.stage = graph.stages[StageKey(file: file, name: name.lowercased())]?.display ?? name
    } else if keyword == "LAUNCH" {
      inner.inLaunch = true
      inner.stage = nil
    }
    return inner
  }

  /// The types a module registers at its top level, by the names its importer writes.
  private func moduleMountTypes(_ file: Int, prefix: String) -> [LintMountType] {
    program.files[file].bound.nodes.compactMap { node in
      guard case .keyword(let keyword) = node.meaning, keyword.name == "REGISTER MOUNT-TYPE"
      else { return nil }
      return lintMountType(node.syntax, file: file, prefix: prefix)
    }
  }

  private func lintMountType(_ syntax: Node, file: Int, prefix: String) -> LintMountType? {
    guard let name = syntax.firstPlainWord?.literal else { return nil }
    return LintMountType(
      written: prefix + name, by: registrationName(file: file, line: syntax.location.line),
      name: name, signed: program.code.handler(in: program.files[file].url, at: syntax.location))
  }

  /// What's wrong with a mount of one of wrappa's own types, as written: a setting its type
  /// doesn't have, one it needs left out, or one written out of another kind. A setting
  /// not known here is read as one that fits.
  private func ownMountProblem(_ written: WrittenMount) -> MountProblem? {
    let fits: [String: JSONValue] = [
      "sha256": .string(String(repeating: "0", count: 64)), "snapshot": false,
      "rebuild-on-contents-change": true, "unpack": true,
    ]
    var use = InstructionUse(options: [], arguments: [])
    for (name, value) in written.settings {
      let known: JSONValue
      switch value {
      case .bare: known = true
      case .value(let value), .written(.literal(let value)): known = value
      case .written(.word(let word)):
        known = word.literal.map(JSONValue.string) ?? fits[name] ?? "unknown"
      case .written(.expression(let expression)):
        let read = Self.lintValue(.expression(expression))
        known = Self.firstUnknown(in: read) != nil ? fits[name] ?? "unknown" : read
      }
      if name == "type" {
        use.arguments.append(known)
      } else {
        use.options.append(.init(name: name, value: known))
      }
    }
    do {
      _ = try MountSpec.parse(use.mount)
      return nil
    } catch {
      return error
    }
  }

  /// One mount checked, and its type asked: its error fails lint, its warnings are shown,
  /// and `unchecked: true` lists the use.
  private mutating func lintMount(
    _ written: WrittenMount?, node: BoundStatement, file: Int, _ place: LintPlace,
    types: [LintMountType]
  ) async {
    let at = node.syntax.location
    guard let written, !lintOwnMount(written, at: at), let type = written.type else { return }
    guard let found = types.last(where: { $0.written == type }) else {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "\(type) isn't a mount type registered where the mount is: wrappa's "
            + "own are store, bind and fetch, and a module's is written through its name "
            + "(<module>::<type>)", location: at))
      return
    }
    let implementation: HandlerImplementation
    let signature: MountTypeSignature
    switch found.signed {
    case .mountType(let program, let signed)?: (implementation, signature) = (program, signed)
    case .unsigned(_, let problem)?:
      problems.append(Problem(check: problem.check, message: problem.message, location: at))
      return
    default: return
    }
    let here: Use = place.inLaunch ? .launch : .build
    guard signature.usedIn.contains(here) else {
      problems.append(
        Problem(
          check: "wrong-context",
          message: "the mount type \(type) is used in "
            + signature.usedIn.map(\.rawValue).sorted().joined(separator: " and ")
            + ", not in a \(here.rawValue): its handler (\(found.by)) says so", location: at))
      return
    }
    let folder = program.files[file].folder
    guard
      let checked = checkMountSettings(
        written, type: type, signature: signature, folder: folder, at: at, reading: .lint)
    else { return }
    let useName = "mount type \(type) (mounted by \(found.by))"
    guard
      let answer = await ask(
        implementation, provider: .mountType, action: "describe", phase: .lint, name: found.name,
        properties: [
          "settings": .object(checked.settings),
          "context": [
            "used-in": .string(here.rawValue),
            "stage": place.stage.map(JSONValue.string) ?? .null,
            "folder": .string(Self.folderText(folder)),
          ],
        ], useName: useName, at: at)
    else { return }
    for warning in answer["warnings"]?.arrayValue ?? [] {
      warnings.append(
        Problem(
          check: "handler-warning",
          message: "\(useName): \(warning.stringValue ?? warning.jsonText)", location: at))
    }
    if answer["unchecked"] == true {
      unchecked.append(
        UncheckedUse(
          keyword: node.syntax.keyword,
          reason: "its mount type can't check it without planning", location: at))
    }
  }
}
