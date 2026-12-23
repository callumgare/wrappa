import Foundation
import WineKit
import WrappaExtensionKit

/// A store a mount's `source` names: `store://<name>[/<path>]`, its root and the path in
/// it; nil for any other path.
func storePath(_ source: String) -> (root: String, inside: String)? {
  guard source.hasPrefix("store://") else { return nil }
  let rest = source.dropFirst("store://".count)
  let parts = rest.split(separator: "/", maxSplits: 1).map(String.init)
  guard let name = parts.first, !name.isEmpty else { return nil }
  return ("store://\(name)", parts.count > 1 ? parts[1] : "")
}

/// The prefix's folder in a tree.
private func prefixIn(_ tree: URL) -> URL {
  tree.appending(path: "SharedSupport/\(PrefixImage.folderName)", directoryHint: .isDirectory)
}

/// The mount type `wine::link` at build: a folder or files in the prefix in place of a
/// store's folder, or a folder in the app, while it lasts (docs/modules/wine/drives-and-links.md § "Links").
struct LinkMount: WrappaMountType {
  static let name = "link"
  static let usableIn: Set<Use> = [.build, .launch]

  @Option(name: "source") var source: String
  @Option(name: "target") var target: String

  /// Where its record and what it set aside are kept, from `Contents/`.
  var folder: String { "SharedSupport/.wine-mounts/\(shortHash(source + "\n" + target))" }

  var writes: [String] { [folder] }

  func place(_ step: any StepContext) async throws {
    if step.phase == .plan {
      if step.usedIn == .launch {
        try WineState.requireMade(step.states, for: "a wine::link mount")
      } else {
        try WineState.requireCreated(step.states, for: "a wine::link mount")
      }
      // docs/modules/wine/drives-and-links.md § "Windows paths" - exactly: never out of the prefix.
      do {
        guard try WindowsPath.read(target) != nil else {
          throw step.refuse("a wine::link mount's target \(target) isn't a Windows path")
        }
      } catch let error as WineError {
        throw step.refuse("a wine::link mount's target: \(error.message)")
      }
    }
    let store = storePath(source)
    if store == nil, source.contains("://") || source.hasPrefix("/") {
      throw step.refuse(
        "a wine::link mount's source is a store's folder (store://…) or a folder in the app, "
          + "not \(source)")
    }
    let storeFolder: URL? =
      if let store {
        try await step.store(store.root, write: true, rebuildOnContentsChange: true)
      } else { nil }
    if step.usedIn == .launch {
      return try await placeAtLaunch(step, store: store, storeFolder: storeFolder)
    }
    let (source, target, folder) = (source, target, folder)
    try await step.work("link \(target)") {
      let tree = try step.tree()
      let linked: URL =
        if let storeFolder, let store {
          store.inside.isEmpty
            ? storeFolder : storeFolder.appending(path: store.inside, directoryHint: .isDirectory)
        } else {
          tree.appending(path: source, directoryHint: .isDirectory)
        }
      let record = tree.appending(path: folder, directoryHint: .isDirectory)
      let fromStore = store != nil
      // Under the session's lock, which may be waited for: off the pool.
      try await offThePool {
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: true)
        // A folder in the app is linked read-only: nothing is ever collected into it.
        try WineSession(folder: record).place(
          try WineLink(
            source: linked, windowsTarget: target, prefix: prefixIn(tree),
            setAside: record.appending(path: "set-aside", directoryHint: .isDirectory),
            seeds: fromStore, collects: fromStore))
      }
    }
  }

  func remove(_ step: any StepContext) async throws {
    if step.usedIn == .launch { return try await removeAtLaunch(step) }
    let (target, folder) = (target, folder)
    try await step.work("unlink \(target)") {
      let record = try step.tree().appending(path: folder, directoryHint: .isDirectory)
      // Under the session's lock, collecting what a program wrote: off the pool.
      try await offThePool {
        let session = WineSession(folder: record)
        // What a program wrote is collected into a store's folder as the link is removed,
        // never into a folder in the app (the link's `collects`).
        for link in try session.read().links { try link.remove() }
        try FileManager.default.removeItem(at: record)
        // The last link's record takes `.wine-mounts` with it.
        let parent = record.deletingLastPathComponent()
        if (try? FileManager.default.contentsOfDirectory(atPath: parent.path))?.isEmpty == true {
          try? FileManager.default.removeItem(at: parent)
        }
      }
    }
  }
}

/// The mount type `wine::registry` at build: a store's `.reg` file layered over the
/// prefix's registry for the keys it owns, composed when placed and split when removed
/// (docs/modules/wine/registry.md § "Registry layers").
struct RegistryMount: WrappaMountType {
  static let name = "registry"
  static let usableIn: Set<Use> = [.build, .launch]

  @Option(name: "source") var source: String
  @Option(name: "owns", repeating: .any) var owns: [JSONValue]
  @Option(name: "include-32-bit") var include32Bit = true

  /// The layers' record, shared by every layer placed, from `Contents/`.
  static let record = "SharedSupport/.wine-layers"

  var writes: [String] { ["\(Self.record)/\(shortHash(source))"] }

  func place(_ step: any StepContext) async throws {
    let owners = try owners(step)
    if step.phase == .plan {
      if step.usedIn == .launch {
        try WineState.requireMade(step.states, for: "a wine::registry mount")
        warnOfBuildEdits(owners, step)
      } else {
        try WineState.requireCreated(step.states, for: "a wine::registry mount")
      }
      try WineState.refuseAlive(step, "placing a wine::registry mount")
    }
    guard let store = storePath(source), !store.inside.isEmpty else {
      throw step.refuse(
        "a wine::registry mount's source is a .reg file in a store (store://<store>/<file>), "
          + "not \(source)")
    }
    let folder = try await step.store(store.root, write: true, rebuildOnContentsChange: true)
    if step.usedIn == .launch {
      let layer = RegistryLayer(
        file: folder.appending(path: store.inside), owns: owners, includes32Bit: include32Bit)
      return try await placeAtLaunch(step, layer: layer)
    }
    let include32Bit = include32Bit
    try await step.work("compose the registry layer \(source)") {
      let tree = try step.tree()
      let layer = RegistryLayer(
        file: folder.appending(path: store.inside), owns: owners, includes32Bit: include32Bit)
      // Under the session's lock, reading and writing the registry: off the pool.
      try await offThePool { try Self.recompose(tree) { $0.append(layer) } }
    }
  }

  func remove(_ step: any StepContext) async throws {
    // docs/extensions/protocol/actions.md § "Mount types" - described again where it's
    // removed, with what's alive there.
    try WineState.refuseAlive(step, "removing a wine::registry mount")
    guard let store = storePath(source) else { return }
    let folder = try await step.store(store.root, write: true, rebuildOnContentsChange: true)
    if step.usedIn == .launch {
      return try await removeAtLaunch(step, file: folder.appending(path: store.inside))
    }
    let source = source
    try await step.work("split the registry layer \(source)") {
      let file = Access.realPathText(folder.appending(path: store.inside))
      let tree = try step.tree()
      // Under the session's lock, reading and writing the registry: off the pool.
      try await offThePool {
        try Self.recompose(tree) { layers in
          layers.removeAll { Access.realPathText($0.file) == file }
        }
      }
    }
  }

  /// Warns, once, of the changes a build's `EDIT --registry` made that this launch's layer
  /// owns, each named with its line, as composing the layer overrides them at every launch
  /// (`registry-edit-owned-at-launch`; docs/modules/wine/registry.md § "Registry layers" - a
  /// build's edit under a key a launch's layer owns).
  func warnOfBuildEdits(_ owners: [RegistryOwner], _ step: any StepContext) {
    let layer = RegistryLayer(
      file: URL(fileURLWithPath: "/"), owns: owners, includes32Bit: include32Bit)
    let owned = (step.states[WineState.registryEdits]?.arrayValue ?? []).compactMap {
      edit -> String? in
      guard let json = edit["change"],
        let change = try? JSONDecoder().decode(RegistryOwner.self, from: Data(json.jsonText.utf8)),
        layer.overrides(change)
      else { return nil }
      let written = edit["edit"]?.stringValue ?? "EDIT --registry"
      return written + (edit["at"]?.stringValue.map { " at \($0)" } ?? "")
    }
    guard !owned.isEmpty else { return }
    (step as? any CorePlanContext)?.warn(
      "this wine::registry mount owns what the build changed in the prefix's registry, so "
        + "composing its layer (\(source)) overrides \(owned.count == 1 ? "it" : "them") at "
        + "every launch: \(owned.joined(separator: "; ")). Put the change in the layer's file "
        + "instead, or leave it out of what the mount owns", check: "registry-edit-owned-at-launch")
  }

  /// `owns`, each a key or `{key, value}`.
  func owners(_ step: any StepContext) throws -> [RegistryOwner] {
    guard !owns.isEmpty else { throw step.refuse("a wine::registry mount owns nothing: give owns") }
    return try owns.map { owner in
      guard
        let owned = try? JSONDecoder().decode(RegistryOwner.self, from: Data(owner.jsonText.utf8))
      else {
        throw step.refuse(
          "a wine::registry mount's owns is a key, or {key, value}, not \(owner.jsonText)")
      }
      return owned
    }
  }

  /// Splits the layers placed into their files, changes which are placed, and composes
  /// them again; with none left, the record goes.
  static func recompose(_ tree: URL, _ change: (inout [RegistryLayer]) -> Void) throws {
    let prefix = prefixIn(tree)
    let folder = tree.appending(path: record, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let session = WineSession(folder: folder)
    try session.update { state in
      var layers = state.registry?.layers ?? []
      var registry = try PrefixRegistry(prefix: prefix)
      if let composition = state.registry {
        // Split, then cleared: the tree keeps nothing a layer owns.
        _ = try RegistryLayers.splitIntoFiles(registry, from: composition)
        RegistryLayers.clear(layers, in: &registry)
        state.registry = nil
      }
      change(&layers)
      if !layers.isEmpty { state.registry = try RegistryLayers.compose(layers, into: &registry) }
      try registry.write(to: prefix)
    }
    if try session.read().registry == nil { try FileManager.default.removeItem(at: folder) }
  }
}
