import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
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
    guard let (sources, stores) = await reads(node, written: written, contents: contents) else {
      return (nil, nil)
    }
    // A store new with each build that the node can write: the step never restored.
    var ownSession: JSONValue = .null
    if writesSessionStore(node) {
      guard let session else { return (nil, nil) }
      ownSession = .string(session)
    }
    if node.keyword == "MOUNT" {
      var description: [String: JSONValue] = [
        "node": node.keyNode, "sources": .array(sources), "stores": .array(stores),
      ]
      if ownSession != .null { description["session"] = ownSession }
      mounts[Self.place(node.at, node.via)] = .object(description)
      return (.object(description), nil)
    }
    guard let alive = aliveInputs(node),
      let (programs, resolved) = programInputs(
        node, before: parent, index: index, position: position, contents: contents)
    else { return (nil, nil) }
    var inputs: JSONValue = [
      "parent": .string(parent),
      "node": node.keyNode,
      "revision": .string(BuilderRevision.value),
      "alive": .array(alive),
      "sources": .array(sources),
      "stores": .array(stores),
      "programs": .array(programs),
      "path": node.searchPath.map { .array($0.map(JSONValue.string)) } ?? .null,
      "unpacker": node.unpacker.map(JSONValue.string) ?? .null,
      "session": ownSession,
    ]
    // docs/extensions/executable-handlers.md § "When it's built" - an execute step's key
    // covers its calls: what each reads beside the tree, as its own key would hold it.
    if let calls = node.execute?.calls {
      guard
        let found = await callInputs(
          calls, before: parent, index: index, position: position, written: written,
          contents: contents)
      else { return (nil, nil) }
      inputs = inputs.setting("calls", .array(found))
    }
    return (inputs, resolved)
  }

  /// What a node reads beside its tree, as its key holds it: its sources (an `ADD`'s, its
  /// mounts' and needs', what a command may read) and the stores it reaches. Nil when one
  /// isn't known yet.
  func reads(_ node: PlannedStep, written: Set<String>, contents: URL?) async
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

  /// An execute step's calls in its key, each as its own node's key would hold what it
  /// reads: its sources, its stores, its programs and its search path. A call's unpinned
  /// download is fetched while looking for a layer, as an `ADD` step's is, and the call
  /// adds that file. Nil when one isn't known yet.
  func callInputs(
    _ calls: [PlannedStep], before parent: String, index: Int, position: Int,
    written: Set<String>, contents: URL?
  ) async -> [JSONValue]? {
    var found: [JSONValue] = []
    for call in calls {
      guard let (sources, stores) = await reads(call, written: written, contents: contents),
        let (programs, _) = programInputs(
          call, before: parent, index: index, position: position, contents: contents)
      else { return nil }
      found.append([
        "sources": .array(sources), "stores": .array(stores), "programs": .array(programs),
        "path": call.searchPath.map { .array($0.map(JSONValue.string)) } ?? .null,
        "unpacker": call.unpacker.map(JSONValue.string) ?? .null,
      ])
    }
    return found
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
    // ADD keeps a file's mode unless --chmod sets it, so the mode is in the key too.
    let keepsModes = !node.options.contains { $0.name == "chmod" }
    return macSource(source, checksum: checksum, modes: keepsModes).map { .some($0) }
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
  /// With `modes`, the permission bits it's added with too, as `ADD` keeps them.
  func macSource(_ path: String, checksum: String?, modes: Bool = false) -> JSONValue? {
    let url = URL(fileURLWithPath: path)
    var entry: [String: JSONValue] = ["path": .string(path)]
    if let checksum {
      entry["checksum"] = .string(checksum)
    } else if isInputPath(path) {
      guard let fingerprint = try? hashing.fingerprint(url) else { return nil }
      entry["fingerprint"] = .string(fingerprint)
    } else {
      guard let hash = try? hashing.hash(url) else { return nil }
      entry["sha256"] = .string(hash)
    }
    if modes {
      guard let found = try? hashing.modes(url) else { return nil }
      entry["modes"] = .string(found)
    }
    return .object(entry)
  }

  /// What a command may read outside the tree, as it could read any of it: every allowed
  /// path, by its hash, and every input's path, by its fingerprint, whether or not the
  /// command names it (docs/building/layers.md § "What a source adds to a key").
  func pathsReadByCommand(_ node: PlannedStep) -> [JSONValue] {
    guard ["RUN", "START"].contains(node.keyword) else { return [] }
    var found = allowedPaths()
    for path in plan.inputAccess.paths.sorted() where path != "*" {
      let fingerprint = (try? hashing.fingerprint(URL(fileURLWithPath: path))) ?? "unreadable"
      found.append(["path": .string(path), "fingerprint": .string(fingerprint)])
    }
    return found
  }

  /// Whether a node mounts a session store writable, or puts one in place for the steps
  /// beside it: what it writes there is gone by the next build, so it's never restored
  /// (docs/building/layers.md § "Build layers" - a step that writes a session store).
  func writesSessionStore(_ node: PlannedStep) -> Bool {
    Self.mounts(of: node).contains { mount in
      guard mount.kind == .store, !mount.snapshot, let (name, _) = mount.storeSource,
        let store = node.stores[name]
      else { return false }
      return store.retention == .session
    } || Self.writtenByNeed(node).contains { node.stores[$0]?.retention == .session }
      // A call that writes one is part of the step.
      || (node.execute?.calls ?? []).contains { writesSessionStore($0) }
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
        lock: store.lock, roots: roots, session: session.map(SessionOwner.build))
    else { return nil }
    if store.retention == .session {
      // Made by this build, so its times are new each build: what it holds is hashed,
      // uncached, so a step reading what an earlier step wrote there can be restored.
      guard
        let hash = try? Checksum.ofSynchronously(Access.realPath(location.contents)).description
      else { return nil }
      entry["sha256"] = .string(hash)
      return .object(entry)
    }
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
      } else if readsLayers, layers.has(key) {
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
    for name in Self.writtenByNeed(node) {
      if let store = node.stores[name] { found.insert(Self.identity(store)) }
    }
    // What an execute step's calls write, as they're part of it.
    for call in node.execute?.calls ?? [] { found.formUnion(writable(call)) }
    return found
  }

  /// What a node's tree has from files of the Mac's an `ADD` put there, after it. An
  /// `ADD` of anything else (a folder, a URL, another stage's path, an archive unpacked)
  /// may cover what's under its destination, so what's there is forgotten.
  func addedFiles(_ node: PlannedStep, to added: [String: URL]) -> [String: URL] {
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

  /// A step's mounts: a `RUN`'s `--mount`s, a `MOUNT`'s own.
  static func mounts(of node: PlannedStep) -> [MountSpec] {
    var values: [JSONValue] = []
    switch node.keyword {
    case "RUN", "START": values = node.options.filter { $0.name == "mount" }.compactMap(\.value)
    case "MOUNT": values = Array(node.arguments.prefix(1))
    // An execute step's `mounts` need, placed as a `RUN`'s mounts are.
    default: values = node.execute?.needs["mounts"]?.arrayValue ?? []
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
