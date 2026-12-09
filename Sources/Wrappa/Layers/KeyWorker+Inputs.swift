import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaLauncherRevision
import WrappaPlanner
import WrappaRuntime

// What goes into a node's key.
// docs/building/layers.md § "Build layers"
// docs/building/layers.md § "What a source adds to a key"
// docs/building/layers.md § "A script's interpreter"
extension KeyWorker {
  // MARK: A node's inputs

  /// A node's inputs, from its parent's key; nil when one isn't known yet. With
  /// `contents`, as the build reaches it: a store written earlier fingerprinted now, a
  /// script's interpreter read from the tree, an unpinned download fetched.
  func inputs(_ index: Int, _ position: Int, parent: String, contents: URL?) async
    -> (JSONValue?, [ResolvedProgram]?)
  {
    guard let keys = stages[index] else { return (nil, nil) }
    let node = keys.nodes[position]
    let written = writtenBefore[index]?[position] ?? []
    var sources: [JSONValue] = []
    var stores: [JSONValue] = []
    // Its store uses: the store's name as written, and whether its fingerprint is in.
    var storeUses: [String: Bool] = [:]
    switch node.keyword {
    case "ADD":
      guard let source = node.arguments.first?.stringValue,
        let found = await addSource(source, node, contents: contents, uses: &storeUses)
      else { return (nil, nil) }
      if let found { sources.append(found) }
    default:
      break
    }
    for mount in Self.mounts(of: node) {
      guard let found = mountSource(mount, node, uses: &storeUses) else { return (nil, nil) }
      if let found { sources.append(found) }
    }
    for (name, fingerprinted) in storeUses.sorted(by: { $0.key < $1.key }) {
      guard let store = node.stores[name],
        let entry = storeInput(
          store, name: name, fingerprinted: fingerprinted, written: written, contents: contents)
      else { return (nil, nil) }
      stores.append(entry)
    }
    sources += inputPathsRead(node)
    if node.keyword == "MOUNT" {
      let description: JSONValue = [
        "node": node.keyNode, "sources": .array(sources), "stores": .array(stores),
      ]
      mounts[Self.place(node.at, node.via)] = description
      return (description, nil)
    }
    guard let alive = aliveInputs(node),
      let (programs, resolved) = programInputs(
        node, before: parent, index: index, position: position, contents: contents)
    else { return (nil, nil) }
    let inputs: JSONValue = [
      "parent": .string(parent),
      "node": node.keyNode,
      "revision": .string(LauncherRevision.value),
      "alive": .array(alive),
      "sources": .array(sources),
      "stores": .array(stores),
      "programs": .array(programs),
      "path": node.searchPath.map { .array($0.map(JSONValue.string)) } ?? .null,
      "unpacker": node.unpacker.map(JSONValue.string) ?? .null,
    ]
    return (inputs, resolved)
  }

  /// What's alive beside a node, as its key holds it: each process's node, and each
  /// mount's description; nil when a mount's isn't known yet.
  func aliveInputs(_ node: PlannedStep) -> [JSONValue]? {
    var alive: [JSONValue] = []
    for entry in node.alive ?? [] {
      switch entry.kind {
      case .process: alive.append(["process": entry.node])
      case .mount:
        guard let mount = mounts[Self.place(entry.at, entry.via)] else { return nil }
        alive.append(["mount": mount])
      }
    }
    return alive
  }

  /// An `ADD`'s source in its key: a file's hash, an input's path's fingerprint, a
  /// checksum, a download's hash, another stage's last key, or a store's use. Nil when it
  /// isn't known yet; `.some(nil)` for nothing to add.
  func addSource(
    _ source: String, _ node: PlannedStep, contents: URL?, uses: inout [String: Bool]
  ) async -> JSONValue?? {
    let checksum = node.options.first { $0.name == "checksum" }?.value?.stringValue
    let lower = source.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
      if let checksum {
        return .some(["download": .string(source), "checksum": .string(checksum)])
      }
      if let known = fetched[source] {
        return .some(["download": .string(source), "sha256": .string(known.sha256)])
      }
      guard let fetch, failed[source] == nil else { return nil }
      let got: Fetched
      do {
        guard let fetched = try await fetch(source) else { return nil }
        got = fetched
      } catch {
        failed[source] = error
        return nil
      }
      fetched[source] = got
      return .some(["download": .string(source), "sha256": .string(got.sha256)])
    }
    if let (stage, _) = StagePath.split(source) {
      guard let last = stageLast(stage) else { return nil }
      return .some(["stage": .string(stage), "key": .string(last)])
    }
    if let (store, _) = StorePath.split(source) {
      let rebuild = node.options.first { $0.name == "rebuild-on-contents-change" }?.value
      uses[store] = (uses[store] ?? false) || rebuild != .bool(false)
      return .some(nil)
    }
    return macSource(source, checksum: checksum).map { .some($0) }
  }

  /// A mount's source in its key; a store's is in its `stores`.
  func mountSource(_ mount: MountSpec, _ node: PlannedStep, uses: inout [String: Bool])
    -> JSONValue??
  {
    if let (store, _) = mount.storeSource {
      uses[store] = (uses[store] ?? false) || mount.rebuildOnContentsChange
      return .some(nil)
    }
    switch mount.kind {
    case .fetch:
      // A fetch pinned by its hash is in its settings; one that isn't, can't be known.
      guard mount.sha256 != nil else { return nil }
      return .some(nil)
    case .bind, .store:
      guard let source = mount.source else { return .some(nil) }
      if let stage = node.stageSources[source] ?? StagePath.split(source)?.stage {
        guard let last = stageLast(stage) else { return nil }
        return .some(["stage": .string(stage), "key": .string(last)])
      }
      let folder = URL(fileURLWithPath: node.folder ?? "/", isDirectory: true)
      return macSource(HostPath.full(source, folder: folder), checksum: nil).map { .some($0) }
    }
  }

  /// A file or folder of the Mac's: its checksum when pinned, its fingerprint when an
  /// input's path gives it, else its hash.
  func macSource(_ path: String, checksum: String?) -> JSONValue? {
    if let checksum { return ["path": .string(path), "checksum": .string(checksum)] }
    let url = URL(fileURLWithPath: path)
    if isInputPath(path) {
      guard let fingerprint = try? hashing.fingerprint(url) else { return nil }
      return ["path": .string(path), "fingerprint": .string(fingerprint)]
    }
    guard let hash = try? hashing.hash(url) else { return nil }
    return ["path": .string(path), "sha256": .string(hash)]
  }

  /// The input paths a command names (`RUN cp ${input.disc}/x …`), each by its
  /// fingerprint, as a command reads what it names.
  func inputPathsRead(_ node: PlannedStep) -> [JSONValue] {
    guard ["RUN", "START"].contains(node.keyword), let command = node.arguments.first else {
      return []
    }
    let text = command.jsonText
    var found: [JSONValue] = []
    for path in plan.inputAccess.paths.sorted() where path != "*" && text.contains(path) {
      let fingerprint = (try? hashing.fingerprint(URL(fileURLWithPath: path))) ?? "unreadable"
      found.append(["path": .string(path), "fingerprint": .string(fingerprint)])
    }
    return found
  }

  /// Whether a path is an input's, or in one.
  func isInputPath(_ path: String) -> Bool {
    plan.inputAccess.paths.contains { input in
      input != "*" && (path == input || path.hasPrefix(input.hasSuffix("/") ? input : input + "/"))
    }
  }

  /// A store a step reaches: its identity, always, and a fingerprint of what it holds
  /// unless the step says its changes don't change what it writes. One an earlier step of
  /// the build may have written is fingerprinted only when reached (G3), without its lock.
  func storeInput(
    _ store: PlannedStore, name: String, fingerprinted: Bool, written: Set<String>,
    contents: URL?
  ) -> JSONValue? {
    var entry: [String: JSONValue] = [
      "retention": .string(store.retention.rawValue), "shared-by": .string(store.sharedBy.rawValue),
      "key": .string(store.key),
    ]
    if store.sharedBy == .appBundleID && store.retention != .session {
      entry["app"] = plan.app.id.map(JSONValue.string) ?? .null
    }
    guard fingerprinted else { return .object(entry) }
    let identity = Self.identity(store)
    if written.contains(identity) && contents == nil { return nil }
    if store.retention == .session && !written.contains(identity) {
      // A session store is new with each build, so it holds nothing until a step writes it.
      entry["fingerprint"] = "empty"
      return .object(entry)
    }
    guard let appID = plan.app.id,
      let location = try? StoreLocation(
        app: appID, key: store.key, retention: store.retention, sharedBy: store.sharedBy,
        lock: store.lock, roots: roots, session: session)
    else { return nil }
    guard let fingerprint = try? hashing.fingerprint(location.contents) else { return nil }
    entry["fingerprint"] = .string(fingerprint)
    return .object(entry)
  }

  /// The programs a step uses, each with its hash when it's outside macOS, and its
  /// interpreter; with the programs as resolved, a script's interpreter found. Nil when an
  /// interpreter isn't known yet.
  func programInputs(
    _ node: PlannedStep, before parent: String, index: Int, position: Int, contents: URL?
  ) -> ([JSONValue], [ResolvedProgram]?)? {
    guard var programs = node.programs else { return ([], nil) }
    var inputs: [JSONValue] = []
    for (offset, program) in programs.enumerated() {
      var resolved = program
      if case .decidedWhenBuilt = program.interpreter {
        guard
          let interpreter = interpreter(
            of: program.path, before: parent, index: index, position: position,
            contents: contents)
        else { return nil }
        resolved.interpreter = interpreter
        programs[offset] = resolved
      }
      guard let input = programInput(resolved) else { return nil }
      inputs.append(input)
    }
    return (inputs, programs)
  }

  func programInput(_ program: ResolvedProgram) -> JSONValue? {
    var input: [String: JSONValue] = ["name": .string(program.name), "path": .string(program.path)]
    if !program.inTree && !ProgramResolver.isMacOSOwn(program.path) {
      guard let hash = try? hashing.hash(URL(fileURLWithPath: program.path)) else { return nil }
      input["sha256"] = .string(hash)
    }
    switch program.interpreter {
    case .none: input["interpreter"] = .null
    case .decidedWhenBuilt: return nil
    case .program(let interpreter):
      guard let found = programInput(interpreter) else { return nil }
      input["interpreter"] = found
    }
    return .object(input)
  }

  /// A script in the tree's interpreter: from the record, the layer at the key before,
  /// the file an `ADD` put there, or, when reached, the tree; nil when none of these knows
  /// (docs/building/layers.md § "A script's interpreter"). What's found is recorded.
  func interpreter(
    of path: String, before key: String, index: Int, position: Int, contents: URL?
  ) -> ResolvedProgram.Interpreter? {
    var line = interpreters.shebang(before: key, path: path)
    if line == nil {
      var file: URL?
      if let contents {
        file = contents.appending(path: path)
      } else if layers.has(key) {
        file = layers.folder(key).appending(path: "tree").appending(path: "Contents")
          .appending(path: path)
      } else if let added = addedBefore[index]?[position][path] {
        file = added
      }
      if let file, FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
        line = Shebang.read(file)?.line ?? ""
        interpreters.record(before: key, path: path, shebang: line!)
      }
    }
    guard let line else { return nil }
    guard let shebang = Shebang.parse(line) else { return ResolvedProgram.Interpreter.none }
    return try? resolver.interpreter(shebang)
  }

  // MARK: Helpers

  /// The key after a stage's last step, by its name in the plan.
  func stageLast(_ name: String) -> String? {
    guard let index = plan.stages.firstIndex(where: { $0.name == name }) else { return nil }
    return stages[index]?.last
  }

  /// The stores a node mounts writable: a `store` mount's link, not a snapshot.
  func writable(_ node: PlannedStep) -> Set<String> {
    var found: Set<String> = []
    for mount in Self.mounts(of: node) where mount.kind == .store && !mount.snapshot {
      if let (name, _) = mount.storeSource, let store = node.stores[name] {
        found.insert(Self.identity(store))
      }
    }
    return found
  }

  /// What a node's tree has from files of the Mac's an `ADD` put there, after it.
  func addedFiles(_ node: PlannedStep, to added: [String: URL]) -> [String: URL] {
    var added = added
    guard node.arguments.count == 2, let source = node.arguments[0].stringValue,
      let destination = node.arguments[1].stringValue, source.hasPrefix("/"),
      !node.options.contains(where: { $0.name == "unpack" })
    else { return added }
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: source, isDirectory: &isFolder),
      !isFolder.boolValue
    else { return added }
    let target =
      destination.hasSuffix("/")
      ? destination + (source as NSString).lastPathComponent : destination
    if let normalized = try? AppPath.normalize(target) {
      added[normalized] = URL(fileURLWithPath: source)
    }
    return added
  }

  /// A step's mounts: a `RUN`'s `--mount`s, a `MOUNT`'s own.
  static func mounts(of node: PlannedStep) -> [MountSpec] {
    var values: [JSONValue] = []
    switch node.keyword {
    case "RUN", "START": values = node.options.filter { $0.name == "mount" }.compactMap(\.value)
    case "MOUNT": values = Array(node.arguments.prefix(1))
    default: break
    }
    return values.compactMap { try? MountSpec.parse($0) }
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
