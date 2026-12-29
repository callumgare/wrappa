import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// What goes into a node's key.
// docs/building/what-builds-keep.md § "Layers"
// docs/building/what-builds-keep.md § "What a source adds to a key"
// docs/building/what-builds-keep.md § "A script's interpreter"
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
    // docs/extensions/extension-points.md § "Which one is used" - an unpacker decided when
    // built: its key is worked out once the archive is read.
    if node.candidates != nil && node.unpackKey == nil && contents == nil { return (nil, nil) }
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
    if node.keyword == "MOUNT" || node.isDetachedRun && !Self.mountOptions(of: node).isEmpty {
      var description: [String: JSONValue] = [
        "node": node.keyNode, "sources": .array(sources), "stores": .array(stores),
      ]
      if ownSession != .null { description["session"] = ownSession }
      let described = withHandlers(.object(description), of: node)
      mounts[Self.place(node.at, node.via)] = described
      if node.keyword == "MOUNT" { return (described, nil) }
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
      "unpacker": node.unpackKey == nil ? node.unpacker.map(JSONValue.string) ?? .null : .null,
      "session": ownSession,
    ]
    inputs = withHandlers(inputs, of: node)
    guard
      let calls = await everyCallInputs(
        node, before: parent, index: index, position: position, written: written,
        contents: contents)
    else { return (nil, nil) }
    for (key, value) in calls { inputs = inputs.setting(key, value) }
    return (inputs, resolved)
  }

  /// A node's inputs with the registered handlers that take part in it, or resolve what it
  /// reads, each by its program's SHA-256 or its block's steps. Its unpackers are there by
  /// those that could unpack it, whichever was chosen, and when.
  /// docs/building/what-builds-keep.md § "Layers"
  private func withHandlers(_ inputs: JSONValue, of node: PlannedStatement) -> JSONValue {
    var inputs = inputs
    let handledBy = node.handledBy.filter { node.unpackKey == nil || $0.point != .unpacker }
    if !handledBy.isEmpty {
      inputs = inputs.setting("handled-by", .array(handledBy.map(\.keyJSON)))
    }
    if let unpackKey = node.unpackKey {
      inputs = inputs.setting("unpacking", unpackKey)
    } else if let candidates = node.candidates {
      inputs = inputs.setting("candidates", .array(candidates.map(\.keyJSON)))
    }
    if !node.resolvedBy.isEmpty {
      inputs = inputs.setting("resolved-by", .array(node.resolvedBy.map(JSONValue.string)))
    }
    return inputs
  }

  /// What's alive beside a node, as its key holds it: each process's node, or, for one
  /// with `MOUNT`s in its `WITH`, its description as a mount's, and each mount's; nil when a
  /// mount's isn't known yet.
  func aliveInputs(_ node: PlannedStatement) -> [JSONValue]? {
    var alive: [JSONValue] = []
    for entry in node.alive ?? [] {
      switch entry.kind {
      case .process where entry.mounts.isEmpty: alive.append(["process": entry.node])
      case .process:
        guard let process = mounts[Self.place(entry.at, entry.via)] else { return nil }
        alive.append(["process": process])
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
    _ source: String, _ node: PlannedStatement, contents: URL?, uses: inout [String: Bool]
  ) async -> JSONValue?? {
    let checksum = node.options.first { $0.name == "checksum" }?.value?.stringValue
    let lower = source.lowercased()
    // docs/extensions/extension-points.md § "Downloading" - a download a registered
    // scheme's handler makes: keyed on its checksum, as any; one no checksum pins is got
    // only as its step runs, so its key isn't known before.
    if node.handledBy.contains(where: { $0.point == .pathScheme && $0.url == source }) {
      guard let checksum else { return nil }
      return .some(["download": .string(source), "checksum": .string(checksum)])
    }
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
    // ADD keeps a file's mode unless an octal --chmod sets it whole, so the mode is in the
    // key too; a symbolic one changes the mode kept.
    let keepsModes = !node.options.contains {
      guard $0.name == "chmod", let text = $0.value?.stringValue else { return false }
      return FileModeChange.isAbsolute(text)
    }
    return macSource(source, checksum: checksum, modes: keepsModes).map { .some($0) }
  }

  /// A mount's source in its key; a store's is in its `stores`.
  func mountSource(_ mount: MountSpec, _ node: PlannedStatement, uses: inout [String: Bool])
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
  /// command names it (docs/building/what-builds-keep.md § "What a source adds to a key").
  func pathsReadByCommand(_ node: PlannedStatement) -> [JSONValue] {
    guard node.keyword == "RUN" else { return [] }
    var found = allowedPaths()
    for path in plan.inputAccess.paths.sorted() where path != "*" {
      let fingerprint = (try? hashing.fingerprint(URL(fileURLWithPath: path))) ?? "unreadable"
      found.append(["path": .string(path), "fingerprint": .string(fingerprint)])
    }
    return found
  }

  /// Whether a node mounts a session store writable, or puts one in place for the steps
  /// beside it: what it writes there is gone by the next build, so it's never restored
  /// (docs/building/what-builds-keep.md § "Layers" - a step that writes a session store).
  func writesSessionStore(_ node: PlannedStatement) -> Bool {
    Self.mounts(of: node).contains { mount in
      guard mount.kind == .store, !mount.snapshot, let (name, _) = mount.storeSource,
        let store = node.stores[name]
      else { return false }
      return store.retention == .session
    } || Self.writtenByNeed(node).contains { node.stores[$0]?.retention == .session }
      // A call that writes one is part of the step.
      || Self.partsRun(node).contains { writesSessionStore($0) }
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
    _ node: PlannedStatement, before parent: String, index: Int, position: Int, contents: URL?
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
  /// (docs/building/what-builds-keep.md § "A script's interpreter"). What's found is recorded.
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
}
