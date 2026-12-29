import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// What a node reads and writes, and how its key names its parts.
extension KeyWorker {
  /// The stores a node mounts writable: a `store` mount's link, not a snapshot.
  func writable(_ node: PlannedStatement) -> Set<String> {
    var found: Set<String> = []
    for mount in Self.mounts(of: node) where mount.kind == .store && !mount.snapshot {
      if let (name, _) = mount.storeSource, let store = node.stores[name] {
        found.insert(Self.identity(store))
      }
    }
    for name in Self.writtenByNeed(node) {
      if let store = node.stores[name] { found.insert(Self.identity(store)) }
    }
    // What the steps run as part of it write: calls, a runner's steps.
    for call in Self.partsRun(node) {
      found.formUnion(writable(call))
    }
    return found
  }

  /// What a node's tree has from files of the Mac's an `ADD` put there, after it. An
  /// `ADD` of anything else (a folder, a URL, another stage's path, an archive unpacked)
  /// may cover what's under its destination, so what's there is forgotten.
  func addedFiles(_ node: PlannedStatement, to added: [String: URL]) -> [String: URL] {
    var added = added
    guard let destination = node.arguments.last?.stringValue else { return [:] }
    var isFolder: ObjCBool = false
    if node.arguments.count == 2, let source = node.arguments[0].stringValue,
      source.hasPrefix("/"), !node.options.contains(where: { $0.name == "unpack" }),
      FileManager.default.fileExists(atPath: source, isDirectory: &isFolder),
      !isFolder.boolValue
    {
      let target =
        destination.hasSuffix("/")
        ? destination + (source as NSString).lastPathComponent : destination
      guard let written = try? AppPath.normalize(target) else { return [:] }
      let normalized = SourceHashing.trimmed(written)
      added = added.filter { $0.key != normalized && !$0.key.hasPrefix(normalized + "/") }
      added[normalized] = URL(fileURLWithPath: source)
      return added
    }
    guard let normalized = try? AppPath.normalize(destination) else { return [:] }
    let covered = SourceHashing.trimmed(normalized)
    if covered.isEmpty || covered == "." || covered == "/" { return [:] }
    return added.filter { $0.key != covered && !$0.key.hasPrefix(covered + "/") }
  }

  /// A step's mounts: a `RUN`'s, its `WITH`'s, or a `MOUNT`'s own.
  static func mounts(of node: PlannedStatement) -> [MountSpec] {
    var values: [JSONValue] = []
    switch node.keyword {
    case "RUN": values = mountOptions(of: node)
    case "MOUNT": values = [node.use.mount]
    // An execute step's `mounts` need, placed as a `RUN`'s mounts are.
    default: values = node.execute?.needs["mounts"]?.arrayValue ?? []
    }
    return values.compactMap { try? MountSpec.parse($0) }
  }

  /// A `RUN`'s mounts as planned, of a registered type or wrappa's own.
  static func mountOptions(of node: PlannedStatement) -> [JSONValue] {
    node.options.filter { $0.name == "mount" }.compactMap(\.value)
  }

  /// What decides a store's folder.
  static func identity(_ store: PlannedStore) -> String {
    "\(store.retention.rawValue) \(store.sharedBy.rawValue) \(store.key)"
  }

  /// Where a node was written, as a key.
  static func place(_ at: SourceLocation, _ via: [String]) -> String {
    "\(at.file):\(at.line):\(at.column) \(via.joined(separator: " "))"
  }
}
