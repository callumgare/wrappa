import WrappaExtensionKit
import WrappaSyntax

// The stores a step reaches: its mounts' and `store://` paths.
extension Planning {
  /// The stores a build step reaches, by the name it's written under: a store mount's
  /// source, a `store://` path in a mount's `source=` or an `ADD`'s source. Each is checked
  /// as a build may reach it and recorded as used; nil when one was reported.
  mutating func storesReached(
    by keyword: String, _ use: InstructionUse, at location: SourceLocation
  )
    -> [String: PlannedStore]?
  {
    checkRebuildFlags(keyword, use, at: location)
    var names: [String] = []
    for mount in mountSpecs(keyword, use) {
      if let (store, _) = mount.storeSource { names.append(store) }
    }
    if keyword == "ADD", case .string(let source)? = use.arguments.first,
      let (store, _) = StorePath.split(source)
    {
      names.append(store)
    }
    var reached: [String: PlannedStore] = [:]
    var failed = false
    for name in names where reached[name] == nil {
      if let store = buildStore(name, at: location) {
        reached[name] = store
      } else {
        failed = true
      }
    }
    return failed ? nil : reached
  }

  /// `rebuild-on-contents-change=false` says a store's changes don't change what the step
  /// writes, so it's only on an `ADD` of a `store://` path or a mount whose source is a
  /// store.
  /// docs/wrapp/instructions/add.md § "ADD", docs/wrapp/instructions/run.md § "RUN"
  /// docs/cli.md § "What it checks"
  mutating func checkRebuildFlags(
    _ keyword: String, _ use: InstructionUse, at location: SourceLocation
  ) {
    var refused: [String] = []
    if keyword == "ADD",
      use.options.contains(where: {
        $0.name == "rebuild-on-contents-change" && $0.value == .bool(false)
      }),
      case .string(let source)? = use.arguments.first, StorePath.split(source) == nil
    {
      refused.append("ADD --rebuild-on-contents-change=false of \(source)")
    }
    for mount in mountSpecs(keyword, use)
    where !mount.rebuildOnContentsChange && mount.storeSource == nil {
      refused.append(
        "a \(mount.kind.rawValue) mount of \(mount.source ?? mount.url ?? "nothing") with "
          + "rebuild-on-contents-change=false")
    }
    for what in refused {
      problems.append(
        Problem(
          check: "rebuild-without-store",
          message: "\(what): rebuild-on-contents-change=false is for a store, whose changes "
            + "can be said not to change what the step writes; anything else is in the key by "
            + "its hash or checksum", location: location))
    }
  }

  /// A step's mounts, as written: a `RUN`'s `--mount`s, a `MOUNT`'s own. One that can't be
  /// read is left out, as the instruction reports it.
  func mountSpecs(_ keyword: String, _ use: InstructionUse) -> [MountSpec] {
    var values: [JSONValue] = []
    switch keyword {
    case "RUN": values = use.options.filter { $0.name == "mount" }.compactMap(\.value)
    case "MOUNT": values = Array(use.arguments.prefix(1))
    default: break
    }
    return values.compactMap { try? MountSpec.parse($0) }
  }

  /// `APP --store`: each a store the target can see, never a session store, and only
  /// with `--executable` (docs/wrapp/instructions/app.md § "APP"). Each is recorded as used.
  mutating func checkAppStores(_ use: InstructionUse, at location: SourceLocation) {
    let named = use.options.filter { $0.name == "store" }.compactMap { $0.value?.stringValue }
    guard !named.isEmpty else { return }
    if !use.options.contains(where: { $0.name == "executable" }) {
      problems.append(
        Problem(
          check: "app-store-needs-executable",
          message: "APP --store is for an app whose own program finds its stores by name: give "
            + "it with --executable on the same APP", location: location))
    }
    for name in named {
      guard let (store, _) = resolveStore(name, at: location) else { continue }
      if store.retention == .session {
        problems.append(
          Problem(
            check: "app-store-session",
            message: "APP --store=\(name) names a session store, which an app with its own "
              + "executable never has: nothing makes a session for its program",
            location: location))
        continue
      }
      _ = recordUse(store, as: name)
    }
  }

  /// The stores a launch reads (`${store.…}`), recorded as used, and as the launch's
  /// (docs/building/planning.md § "Its schema" - `stores[].launch`).
  mutating func recordStoresRead() {
    for (id, written) in scope.storesRead {
      guard let store = stores.declared[id] else { continue }
      if let folder = store.folder, store.lockKnown {
        stores.used[folder, default: []].insert(written)
        stores.readByLaunch.insert(folder)
      }
    }
    scope.storesRead = []
  }
}

extension Planning {
  /// docs/wrapp/instructions/return.md § "RETURN" - a `RETURN STORE` must give `--key`,
  /// and one without fails `lint` wherever it is, its instruction used or not.
  mutating func checkReturnedStoreKeys() {
    func walk(_ nodes: [BoundStatement]) {
      for node in nodes {
        if let made = node.returned, made.name == "STORE", KindOptions(node.syntax)["key"] == nil {
          problems.append(
            Problem(
              check: "store-key-needed",
              message: "RETURN STORE gives its --key: the caller's AS name is only its name in "
                + "the caller's file", location: node.syntax.location))
        }
        walk(node.body ?? [])
        for branch in node.branches { walk(branch) }
      }
    }
    for file in program.files { walk(file.bound.nodes) }
  }
}
