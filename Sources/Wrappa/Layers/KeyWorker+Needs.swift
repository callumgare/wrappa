import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// What a node reads beside its tree, and what an execute step's needs and calls add to
// its key.
// docs/building/what-builds-keep.md § "Layers"
extension KeyWorker {
  /// What a node reads beside its tree, as its key holds it: its sources (an `ADD`'s, its
  /// mounts' and needs', what a command may read) and the stores it reaches. Nil when one
  /// isn't known yet.
  func reads(_ node: PlannedStatement, written: Set<String>, contents: URL?) async
    -> (sources: [JSONValue], stores: [JSONValue])?
  {
    var sources: [JSONValue] = []
    var stores: [JSONValue] = []
    // Its store uses: the store's name as written, and whether its fingerprint is in.
    var storeUses: [String: Bool] = [:]
    if node.keyword == "ADD" {
      guard let source = node.arguments.first?.stringValue,
        let found = await addSource(source, node, contents: contents, uses: &storeUses)
      else { return nil }
      if let found { sources.append(found) }
    }
    guard let beside = mountAndNeedSources(node, uses: &storeUses) else { return nil }
    sources += beside
    // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a mount type's
    // setting that's a store:// path: the store's identity, and what it holds unless
    // rebuild-on-contents-change=false, as on a store mount.
    for handling in node.handledBy where handling.point == .mountType {
      for name in handling.settingStores {
        storeUses[name] = (storeUses[name] ?? false) || handling.rebuildOnContentsChange
      }
    }
    for (name, fingerprinted) in storeUses.sorted(by: { $0.key < $1.key }) {
      guard let store = node.stores[name],
        let entry = storeInput(
          store, name: name, fingerprinted: fingerprinted, written: written, contents: contents)
      else { return nil }
      stores.append(entry)
    }
    sources += pathsReadByCommand(node)
    return (sources, stores)
  }

  /// What a node's calls add to its key: an execute step's (`calls`), and a scheme's
  /// download's (`handled-by-calls`). Nil when one isn't known yet.
  func everyCallInputs(
    _ node: PlannedStatement, before parent: String, index: Int, position: Int,
    written: Set<String>, contents: URL?
  ) async -> [String: JSONValue]? {
    var inputs: [String: JSONValue] = [:]
    // docs/extensions/executable-handlers.md § "When it's built" - an execute step's key
    // covers its calls: what each reads beside the tree, as its own key would hold it.
    if let calls = node.execute?.calls {
      guard
        let found = await callInputs(
          calls, before: parent, index: index, position: position, written: written,
          contents: contents)
      else { return nil }
      inputs["calls"] = .array(found)
    }
    // docs/extensions/protocol/actions.md § "Resolving" - a scheme's download's calls,
    // as an execute step's are.
    var handlingCalls: [JSONValue] = []
    for handling in node.handledBy where !handling.calls.isEmpty {
      guard
        let found = await callInputs(
          handling.calls, before: parent, index: index, position: position, written: written,
          contents: contents)
      else { return nil }
      handlingCalls.append(.array(found))
    }
    if !handlingCalls.isEmpty { inputs["handled-by-calls"] = .array(handlingCalls) }
    // docs/extensions/extension-points.md § "Its forms" - a command runner's steps are
    // part of its RUN's step: what each reads beside the tree, as a call's is; an
    // editor's of its EDIT's, and a mount type's place and remove steps of its step's
    // (docs/extensions/extension-points.md § "REGISTER EDITOR", § "REGISTER MOUNT-TYPE").
    var runnerSteps: [JSONValue] = []
    for handling in node.handledBy where Self.runsSteps(handling) {
      guard
        let found = await callInputs(
          handling.allSteps.filter { $0.when != .planned }, before: parent, index: index,
          position: position, written: written, contents: contents)
      else { return nil }
      runnerSteps.append(.array(found))
    }
    if !runnerSteps.isEmpty { inputs["runner-steps"] = .array(runnerSteps) }
    return inputs
  }

  /// Whether a handling's steps are run as part of its node's: a command runner's, an
  /// editor's, a mount type's.
  static func runsSteps(_ handling: PlannedHandling) -> Bool {
    [.commandRunner, .editor, .mountType].contains(handling.point)
  }

  /// The steps run as part of a node's: an execute step's calls, a scheme's download's
  /// calls and a command runner's steps, each as the steps it runs.
  static func partsRun(_ node: PlannedStatement) -> [PlannedStatement] {
    let handled = node.handledBy.flatMap {
      $0.calls + (runsSteps($0) ? $0.allSteps.filter { $0.when != .planned } : [])
    }
    return ((node.execute?.calls ?? []) + handled).flatMap(\.executed)
  }

  /// An execute step's calls in its key, each as its own node's key would hold what it
  /// reads: its sources, its stores, its programs and its search path. A call's unpinned
  /// download is fetched while looking for a layer, as an `ADD` step's is, and the call
  /// adds that file. Nil when one isn't known yet.
  func callInputs(
    _ calls: [PlannedStatement], before parent: String, index: Int, position: Int,
    written: Set<String>, contents: URL?
  ) async -> [JSONValue]? {
    var found: [JSONValue] = []
    // A call to another code instruction: each of its execute steps, and its own calls.
    for call in calls.flatMap(\.executed) {
      guard let (sources, stores) = await reads(call, written: written, contents: contents),
        let (programs, _) = programInputs(
          call, before: parent, index: index, position: position, contents: contents)
      else { return nil }
      var entry: JSONValue = [
        "sources": .array(sources), "stores": .array(stores), "programs": .array(programs),
        "path": call.searchPath.map { .array($0.map(JSONValue.string)) } ?? .null,
        "unpacker": call.unpacker.map(JSONValue.string) ?? .null,
      ]
      // What's part of it in turn: its own calls, its scheme's calls, its runner's steps.
      guard
        let nested = await everyCallInputs(
          call, before: parent, index: index, position: position, written: written,
          contents: contents)
      else { return nil }
      for (key, value) in nested.sorted(by: { $0.key < $1.key }) {
        entry = entry.setting(key, value)
      }
      found.append(entry)
    }
    return found
  }

  /// What a node's mounts and an execute step's needs read from outside its tree; nil
  /// when one isn't known yet.
  func mountAndNeedSources(_ node: PlannedStatement, uses: inout [String: Bool]) -> [JSONValue]? {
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
  /// (docs/building/what-builds-keep.md § "Layers";
  /// docs/extensions/protocol/needs.md § "What it needs" - a store a stores need names is used as a mount of it is).
  func executeSources(
    _ execute: PlannedExecute, _ node: PlannedStatement, uses: inout [String: Bool]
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
  static func writtenByNeed(_ node: PlannedStatement) -> [String] {
    (node.execute?.needs["stores"]?.arrayValue ?? []).compactMap { item in
      guard item["write"] == .bool(true), let path = item["path"]?.stringValue else { return nil }
      return StorePath.split(path)?.0
    }
  }
}
