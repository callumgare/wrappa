import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// What an execute step's needs add to its key.
// docs/building/layers.md § "Build layers"
extension KeyWorker {
  /// What a node's mounts and an execute step's needs read from outside its tree; nil
  /// when one isn't known yet.
  func mountAndNeedSources(_ node: PlannedStep, uses: inout [String: Bool]) -> [JSONValue]? {
    var sources: [JSONValue] = []
    for mount in Self.mounts(of: node) {
      guard let found = mountSource(mount, node, uses: &uses) else { return nil }
      if let found { sources.append(found) }
    }
    if let execute = node.execute {
      guard let found = executeSources(execute, node, uses: &uses) else { return nil }
      sources += found
    }
    return sources
  }

  /// What an execute step's needs read from outside its tree, in its key as a step's
  /// sources are: each `fs-access` path's fingerprint (or its checksum), each `downloads`
  /// path's (its checksum, a stage's key, a path of the Mac's fingerprint; a URL not
  /// pinned is in its needs, as a `RUN`'s request is), and the stores its `stores` need
  /// names, fingerprinted unless it says their changes don't change what it writes. Its
  /// mounts are among the step's mounts. Nil when one isn't known yet
  /// (docs/building/layers.md § "Build layers"; docs/extensions/extension-protocol.md §
  /// "What it needs" - a store a stores need names is used as a mount of it is).
  func executeSources(
    _ execute: PlannedExecute, _ node: PlannedStep, uses: inout [String: Bool]
  ) -> [JSONValue]? {
    var found: [JSONValue] = []
    for item in execute.needs["fs-access"]?.arrayValue ?? [] {
      guard let path = item["path"]?.stringValue else { continue }
      guard let source = macSource(path, checksum: item["checksum"]?.stringValue) else {
        return nil
      }
      found.append(source)
    }
    for item in execute.needs["downloads"]?.arrayValue ?? [] {
      guard let path = item["path"]?.stringValue else { continue }
      let checksum = item["checksum"]?.stringValue
      if let (stage, _) = StagePath.split(path) {
        guard let last = stageLast(stage) else { return nil }
        found.append(["stage": .string(stage), "key": .string(last)])
      } else if path.contains("://") {
        if let checksum {
          found.append(["download": .string(path), "checksum": .string(checksum)])
        }
      } else {
        guard let source = macSource(path, checksum: checksum, modes: true) else { return nil }
        found.append(source)
      }
    }
    for item in execute.needs["stores"]?.arrayValue ?? [] {
      guard let path = item["path"]?.stringValue, let (name, _) = StorePath.split(path) else {
        continue
      }
      uses[name] = (uses[name] ?? false) || item["rebuild-on-contents-change"] != .bool(false)
    }
    return found
  }

  /// The stores an execute step's `stores` need lets it write, by their names.
  static func writtenByNeed(_ node: PlannedStep) -> [String] {
    (node.execute?.needs["stores"]?.arrayValue ?? []).compactMap { item in
      guard item["write"] == .bool(true), let path = item["path"]?.stringValue else { return nil }
      return StorePath.split(path)?.0
    }
  }
}
