import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaRuntime

// Mounts and stores, when a step is built: docs/wrapp/instructions/run.md § "RUN" (its
// mounts), § "MOUNT", § "UNMOUNT", and docs/wrapp/stores.md § "Mounting a store".
extension BuildStepContext {
  /// Checked again as it's placed: a bind's path of the Mac's when it's read.
  package func checkMount(_ mount: MountSpec) async throws {}

  /// A `RUN`'s mounts, placed before its command starts, in the order written; one that
  /// fails removes those placed before it.
  package func placeMounts(_ specs: [MountSpec]) async throws -> [PlacedMount] {
    guard let mounts else { throw Refusal("nothing can be mounted here") }
    // docs/wrapp/stores.md § "How a lock is held" - the locks a step takes at once are
    // taken in their keys' order, so two builds each needing the same ones never each
    // hold one the other waits for. Each is held here until the mounts hold it too.
    var early: [StoreLockKey] = []
    let reached = Set(specs.compactMap { $0.storeSource.flatMap { stores[$0.store] } })
    var placed: [PlacedMount] = []
    do {
      for store in reached.filter({ $0.lock != nil }).sorted(by: Self.lockOrder) {
        if let lock = try await mounts.open(store).1 { early.append(lock) }
      }
      for spec in specs {
        let mount = try await place(spec, name: nil)
        if let outside = mount.outside { placedOutside.append(outside) }
        placed.append(PlacedMount(id: await mounts.add(mount)))
      }
    } catch {
      await removeMounts(placed)
      for lock in early { await mounts.release(lock) }
      throw error
    }
    for lock in early { await mounts.release(lock) }
    return placed
  }

  /// The order locks are taken in: by key, then sharing.
  static func lockOrder(_ first: BuildStore, _ second: BuildStore) -> Bool {
    let one = first.lock.map { ($0.key, $0.sharedBy.rawValue) } ?? ("", "")
    let two = second.lock.map { ($0.key, $0.sharedBy.rawValue) } ?? ("", "")
    return one < two
  }

  /// Removes a step's mounts once it's done, newest first.
  package func removeMounts(_ placed: [PlacedMount]) async {
    guard let mounts else { return }
    for mount in placed.reversed() {
      guard let inPlace = await mounts.take(placed: mount.id) else { continue }
      await mounts.remove(inPlace)
      if let outside = inPlace.outside, let index = placedOutside.firstIndex(of: outside) {
        placedOutside.remove(at: index)
      }
    }
  }

  /// docs/wrapp/instructions/mount.md § "MOUNT" - in place until its `UNMOUNT`, or its
  /// stage's end.
  package func keepMount(_ spec: MountSpec) async throws {
    guard let mounts else { throw Refusal("nothing can be mounted here") }
    let mount = try await place(spec, name: place.asName)
    await mounts.keep(mount)
  }

  /// docs/wrapp/instructions/unmount.md § "UNMOUNT" - removes the mount, waiting for nothing.
  package func unmount(_ name: String) async throws {
    if let typed = await mounts?.take(keptType: name) {
      try await typed.remove()
      return
    }
    guard let mount = await mounts?.take(kept: name) else {
      throw Refusal("no mount named \(name) is in place here")
    }
    await mounts?.remove(mount)
  }

  /// docs/wrapp/paths.md § "`store://`" - a file or folder in a store's `contents/`,
  /// read as a mount could: the store opened, and its lock held until the step ends.
  package func storeFile(_ name: String, path: String) async throws -> URL {
    guard let mounts, let store = stores[name] else {
      throw Refusal("the store \(name) isn't one this step reaches")
    }
    let (location, lock) = try await mounts.open(store)
    if let lock { stepLocks.append(lock) }
    let file = try Self.inStore(path, location: location)
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      throw Refusal("store://\(name)/\(path) isn't there")
    }
    return file
  }

  /// Lets go of what the step held: its store locks, and any mount it left.
  package func finish() async {
    guard let mounts else { return }
    for lock in stepLocks { await mounts.release(lock) }
    stepLocks = []
  }

  /// A path in a store's `contents/`, which mustn't leave it through a link.
  static func inStore(_ path: String, location: StoreLocation) throws -> URL {
    let file = try AppPath.resolve(path, in: location.contents)
    let real = Access.realPath(file).pathComponents
    guard real.starts(with: Access.realPath(location.contents).pathComponents) else {
      throw Refusal("store://…/\(path) leads out of the store \(location.key)")
    }
    return file
  }

  /// Places one mount at its target, which must not be in the tree yet
  /// (docs/wrapp/instructions/run.md § "RUN" - a target that already exists fails the
  /// step, naming it).
  private func place(_ spec: MountSpec, name: String?) async throws -> MountInPlace {
    let shown = try AppPath.normalize(spec.target)
    let trimmed = shown.hasSuffix("/") ? String(shown.dropLast()) : shown
    guard !trimmed.isEmpty, trimmed != ".." else {
      throw Refusal("a mount's target is a path in the app, not \(spec.target)")
    }
    let tree = AppTree(contents: contents)
    let target = try tree.placeable(contents.appending(path: trimmed))
    var info = stat()
    if lstat(target.path(percentEncoded: false), &info) == 0 {
      throw Refusal(
        "the mount's target \(trimmed) is already in the tree: a mount is placed where nothing "
          + "is")
    }
    // The folders above it that aren't there are made, and removed with it if empty.
    var made: [URL] = []
    var folder = target.deletingLastPathComponent()
    while !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
      made.append(folder)
      folder = folder.deletingLastPathComponent()
    }
    try tree.makeFolder(target.deletingLastPathComponent())
    var mount = MountInPlace(
      tree: tree, target: target, madeFolders: made, lock: nil, outside: nil, name: name,
      stage: place.stage)
    do {
      switch spec.kind {
      case .store: try await placeStore(spec, at: target, into: &mount)
      case .bind:
        if spec.storeSource != nil {
          try await placeStore(spec, at: target, into: &mount, clone: true)
        } else {
          try await placeBind(spec, at: target)
        }
      case .fetch: try await placeFetch(spec, at: target)
      }
    } catch {
      await mounts?.remove(mount)
      throw error
    }
    return mount
  }

  /// A store: a link to its `contents/` (or a folder in it), so what the step changes
  /// there it changes in the store; with `snapshot`, or for a `bind` of its `store://`
  /// path, a clone of what it holds, so what it changes is thrown away
  /// (docs/wrapp/stores.md § "Mounting a store", docs/wrapp/instructions/run.md § "RUN").
  private func placeStore(
    _ spec: MountSpec, at target: URL, into mount: inout MountInPlace, clone: Bool = false
  ) async throws {
    guard let mounts, let (name, path) = spec.storeSource, let store = stores[name] else {
      throw Refusal("the store \(spec.source ?? "") isn't one this step reaches")
    }
    let (location, lock) = try await mounts.open(store)
    mount.lock = lock
    let source = try Self.inStore(path, location: location)
    if clone {
      // A bind reads what's there, as a bind of a path of the Mac's does.
      guard FileManager.default.fileExists(atPath: source.path(percentEncoded: false)) else {
        throw Refusal("the mount's source \(spec.source ?? "") isn't there")
      }
    } else if !path.isEmpty {
      try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }
    let real = Access.realPath(source)
    if spec.snapshot || clone {
      // Its lock is held while it's in place all the same, as for any mount of the store.
      try FileManager.default.copyItem(at: real, to: target)
    } else {
      try FileManager.default.createSymbolicLink(at: target, withDestinationURL: real)
      mount.outside = real
    }
  }

  /// A bind: a writable clone of a path of the Mac's, or of another stage's file
  /// (docs/wrapp/instructions/run.md § "RUN").
  private func placeBind(_ spec: MountSpec, at target: URL) async throws {
    guard let source = spec.source else { throw Refusal("a bind mount names its source=") }
    let from: URL
    if let planned = stageSources[source] {
      guard let split = MountSpec.stagePath(planned) else {
        throw Refusal("\(source) isn't a stage's path")
      }
      let stageTree = try stageContents(split.stage)
      let file = try AppPath.resolve(split.path, in: stageTree)
      guard
        Access.realPath(file).pathComponents.starts(
          with: Access.realPath(stageTree).pathComponents)
      else { throw Refusal("\(source) leads out of the stage \(split.stage)'s tree") }
      from = file
    } else {
      let full = HostPath.full(source, folder: folder ?? contents)
      // Copied by wrappa: the step reads the copy, never the source.
      // docs/extensions/executable-handlers.md § "What it may reach"
      from = try allowedRead(full, checksum: nil)
    }
    let real = Access.realPath(from)
    guard FileManager.default.fileExists(atPath: real.path(percentEncoded: false)) else {
      throw Refusal("the mount's source \(source) isn't there")
    }
    try FileManager.default.copyItem(at: real, to: target)
  }

  /// A fetch: its URL downloaded by its `sha256` into the download cache and cloned in,
  /// or unpacked: all of it, or the one file `unpack=` names
  /// (docs/wrapp/instructions/run.md § "RUN").
  private func placeFetch(_ spec: MountSpec, at target: URL) async throws {
    guard let url = spec.url, let hash = spec.sha256 else {
      throw Refusal("a fetch mount gives its --url and its --sha256")
    }
    let name = RequestURL.name(of: url) ?? "download"
    let file = try await download(
      url, checksum: "sha256:\(hash)", mirrors: spec.mirrors, name: name)
    // docs/extensions/extension-points.md § "REGISTER UNPACKER" - a registered unpacker
    // unpacks all of it, and the path asked for is taken from there.
    if let unpack = spec.unpack {
      var path: String?
      if case .path(let inside) = unpack { path = inside }
      if case .at(let folder)? = try await unpackWithHandler(
        file, level: 0, path: path, temporary: temporary, mount: url)
      {
        let found = try path.map { try Add.inUnpacked($0, folder: folder) } ?? folder
        try FileManager.default.moveItem(at: found, to: target)
        return
      }
    }
    let temporary = temporary
    switch spec.unpack {
    case nil:
      try FileManager.default.moveItem(at: file, to: target)
    case .all:
      try await offThePool { try Unpacker.unpackAll(file, into: target, temporary: temporary) }
    case .path(let path):
      let folder = temporary.appending(
        path: "unpacked-\(UUID().uuidString)", directoryHint: .isDirectory)
      let found = try await offThePool {
        try Unpacker.extract(path, from: file, into: folder, temporary: temporary)
      }
      try FileManager.default.moveItem(at: found, to: target)
    }
  }
}

extension MountSpec {
  /// `stage://<stage>/<path>`'s stage and path.
  static func stagePath(_ text: String) -> (stage: String, path: String)? {
    guard text.lowercased().hasPrefix("stage://") else { return nil }
    let rest = text.dropFirst("stage://".count)
    guard let slash = rest.firstIndex(of: "/") else { return (String(rest), "") }
    return (String(rest[..<slash]), String(rest[rest.index(after: slash)...]))
  }
}

// What an execute step's work reaches: its needs granted, and the sandbox they make
// (docs/extensions/executable-handlers.md § "What it may reach").
extension BuildStepContext {
  /// A `stores` need: the store opened and locked until the step ends, and the folder in
  /// its `contents/` the work reaches.
  /// docs/extensions/protocol/needs.md § "What it needs" - locked while the work runs
  package func storeFolder(_ name: String, path: String, write: Bool) async throws -> URL {
    guard let mounts, let store = stores[name] else {
      throw Refusal("the store \(name) isn't one this step reaches")
    }
    let (location, lock) = try await mounts.open(store)
    if let lock { stepLocks.append(lock) }
    let folder = try Self.inStore(path, location: location)
    if write {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      grantedWrites.append(folder)
    } else {
      grantedReads.append(folder)
    }
    return folder
  }

  /// A program an `fs-access` need names, found as a `RUN`'s `--uses` is: its path as
  /// found, and the step's search path with it.
  package func neededProgram(_ name: String) async throws -> (path: String, searchPath: [String]) {
    let searchPath = try await usePrograms([name])
    let resolver = ProgramResolver(
      searchPath: session?.searchPath ?? ProgramResolver.macOSFolders, access: access,
      tree: contents)
    let path = (try? resolver.resolve(name))??.path ?? name
    return (path, searchPath)
  }

  /// The sandbox an execute step's handler runs in: its tree and temporary folder to
  /// write, with what its mounts and `stores` needs let it write; its own implementation,
  /// the paths and programs its needs name and the stores it reads, to read and run; the
  /// network only with `network-access`. Never what the build may read but it didn't say
  /// it needs (docs/extensions/executable-handlers.md § "What it may reach"). A download's, with no
  /// tree, writes only its temporary folder and what its needs let it write
  /// (docs/extensions/protocol/actions.md § "Resolving").
  package func handlerSandbox(own: [URL], exact: [URL], network: Bool, tree: Bool = true) async
    -> SandboxProfile
  {
    let outside = placedOutside + (await mounts?.outside ?? [])
    let written = tree ? [contents.deletingLastPathComponent(), temporary] : [temporary]
    return SandboxProfile(
      readWrite: written + (tree ? outside : []) + grantedWrites,
      readOnly: own + reads + programPaths + grantedReads, network: network,
      exact: exact + programLinks)
  }
}
