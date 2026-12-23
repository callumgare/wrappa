import CryptoKit
import Foundation
import WineKit
import WrappaExtensionKit

/// The editor for `EDIT --registry`, `--registry-remove` and `--registry-import`, whose
/// default target is the prefix: the files written directly with nothing of Wine's
/// alive, or a `.reg` of the change given to `wine regedit /S` beside a started server
/// (docs/modules/wine/registry.md § "Editing the registry").
struct RegistryEditor: WrappaEditor {
  /// One edit as written: its option and value.
  struct Written: Sendable {
    var option: String
    var value: String
  }

  func body(_ step: any StepContext, editing edit: EditorUse) async throws {
    guard step.usedIn == .build else {
      throw step.refuse(
        "the wine module's registry editor isn't taken in a launch: keep a key's values with "
          + "a wine::registry mount")
    }
    let written = edit.options.map { Written(option: $0.name, value: $0.value?.stringValue ?? "") }
    var imports: [String: URL] = [:]
    for item in written {
      switch item.option {
      case "registry":
        let parsed = try Self.parse { try RegistryEdit.set(item.value) }
        if step.phase == .plan { try Self.checkFeatures(parsed, step) }
      case "registry-remove":
        _ = try Self.parse { try RegistryEdit.remove(item.value) }
      default:
        // docs/modules/wine/registry.md § "Editing the registry" - its file read as the step's own.
        imports[item.value] = try await step.fsAccess(item.value, checksum: nil)
      }
    }
    if step.phase == .plan {
      _ = try WineState.requireInstalled(step.states, for: "EDIT --registry")
      try WineState.requireCreated(step.states, for: "EDIT --registry")
      if Self.isThePrefix(edit.target) { try await Self.record(written, step) }
    }
    let target = edit.target
    let imported = imports
    // Which it is was decided when planned, and carried: a build's context has no `alive`.
    // Only the server's own prefix goes through regedit, as it's the tree the server
    // holds; another prefix is edited directly:
    // docs/modules/wine/registry.md § "Editing the registry" - exactly, at build
    let throughRegedit: Bool
    if step.phase == .plan {
      throughRegedit =
        Self.isThePrefix(target) && WineState.aliveWine(edit.context.json["alive"]) != nil
      (step as? any CorePlanContext)?.carry("regedit", .bool(throughRegedit))
    } else {
      throughRegedit = (step as? any CoreModuleStepContext)?.carried["regedit"]?.boolValue ?? false
    }
    guard throughRegedit else {
      try await step.work("edit the registry") {
        let prefix = try step.tree().appending(path: target, directoryHint: .isDirectory)
        var registry = try PrefixRegistry(prefix: prefix)
        for change in try Self.edits(written, imports: imported) { try registry.apply(change) }
        try registry.write(to: prefix)
      }
      return
    }
    // docs/modules/wine/registry.md § "Editing the registry" - beside a live server, through
    // regedit, so the server takes it.
    let name = "wrappa-registry-\(Self.hash(written)).reg"
    let label = "edit the registry through regedit"
    try await step.work(label) {
      let file = try Self.temp(step, target).appending(path: name)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Self.regeditFile(try Self.edits(written, imports: imported)).write(to: file)
    }
    try await step.call(
      "RUN", options: [], arguments: [.string("wine regedit /S 'C:\\windows\\temp\\\(name)'")])
    try await step.work(label) {
      try? FileManager.default.removeItem(at: try Self.temp(step, target).appending(path: name))
    }
  }

  /// Records each change a set or remove makes to the prefix, and where, in the module's
  /// `registry-edits`, so a launch's `wine::registry` mount that owns one warns of it
  /// (docs/modules/wine/registry.md § "Registry layers" - a build's edit under a key a launch's
  /// layer owns). An import's keys aren't known until its file is read, in the work.
  static func record(_ written: [Written], _ step: any StepContext) async throws {
    var edits = step.states[WineState.registryEdits]?.arrayValue ?? []
    let at = WineState.written(step)
    for item in written {
      // The change as a layer's owner is written (`wine::registry`'s `owns`): a key, or
      // `{key, value}`, a default value's name `@`.
      let json: JSONValue
      switch try? parse({
        item.option == "registry"
          ? try RegistryEdit.set(item.value) : try RegistryEdit.remove(item.value)
      }) {
      case .set(let key, let name, _)?, .removeValue(let key, let name)?:
        json = ["key": .string(key), "value": .string(name ?? "@")]
      case .removeKey(let key)?:
        json = .string(key)
      default:
        continue
      }
      edits.append([
        "change": json, "at": at.map(JSONValue.string) ?? .null,
        "edit": .string("EDIT --\(item.option)=\(item.value)"),
      ])
    }
    try await step.set(WineState.registryEdits, to: .array(edits))
  }

  /// Whether a target is the module's prefix, `SharedSupport/wine-prefix`, as written in
  /// any of its forms (`./…`, a trailing `/`).
  static func isThePrefix(_ target: String) -> Bool {
    var path = target
    while path.hasPrefix("./") { path.removeFirst(2) }
    while path.hasSuffix("/") { path.removeLast() }
    return path + "/" == WineScheme.prefixFolder
  }

  static func temp(_ step: any StepContext, _ target: String) throws -> URL {
    try step.tree().appending(path: "\(target)/drive_c/windows/temp", directoryHint: .isDirectory)
  }

  static func parse(_ read: () throws -> RegistryEdit) throws -> RegistryEdit {
    do {
      return try read()
    } catch let error as WineError {
      throw Refusal(error.message)
    }
  }

  /// The edits, in order, each import read from its file.
  static func edits(_ written: [Written], imports: [String: URL]) throws -> [RegistryEdit] {
    try written.map { item in
      switch item.option {
      case "registry": try parse { try RegistryEdit.set(item.value) }
      case "registry-remove": try parse { try RegistryEdit.remove(item.value) }
      default:
        .importFile(
          try RegistryFile(contentsOf: imports[item.value] ?? URL(fileURLWithPath: item.value)))
      }
    }
  }

  /// docs/modules/wine/running-programs.md § "Running programs" - a program's `ColorDepth` needs
  /// `color-depth` (`feature-missing`).
  static func checkFeatures(_ edit: RegistryEdit, _ step: any StepContext) throws {
    guard case .set(let key, let name, _) = edit, name?.lowercased() == "colordepth",
      key.lowercased().hasSuffix("\\mac driver")
    else { return }
    let version = try WineState.requireInstalled(step.states, for: "EDIT --registry")
    guard version.has.contains(.colorDepth) else {
      throw CoreRefusal(
        "feature-missing",
        "EDIT --registry of ColorDepth needs a Wine with the feature color-depth, which "
          + "\(version.id) lacks")
    }
  }

  /// The change as a file regedit reads: `Windows Registry Editor Version 5.00`, which
  /// `data` writes as UTF-16 with its byte-order mark, as Wine's regedit reads `REGEDIT4`
  /// in the ANSI code page and would garble anything not ASCII.
  static func regeditFile(_ edits: [RegistryEdit]) -> RegistryFile {
    var file = RegistryFile(dialect: .regedit5)
    func full(_ key: String) -> String {
      guard let (root, rest) = RegistryRoot.split(key) else { return key }
      return rest.isEmpty ? root.regeditName : "\(root.regeditName)\\\(rest)"
    }
    for edit in edits {
      switch edit {
      case .set(let key, let name, let data):
        file.append(
          .key(RegistryKey(path: full(key), values: [RegistryValue(name: name, data: data)])))
      case .removeValue(let key, let name):
        file.append(
          .key(RegistryKey(path: full(key), values: [RegistryValue(name: name, data: .delete)])))
      case .removeKey(let key):
        file.append(.deleteKey(full(key)))
      case .importFile(let imported):
        file.append(contentsOf: imported.entries)
      }
    }
    return file
  }

  /// The first 16 hex digits of the SHA-256 of the edits as written.
  static func hash(_ written: [Written]) -> String {
    let text = written.map { "\($0.option)=\($0.value)" }.joined(separator: "\n")
    return SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }
      .joined()
  }
}
