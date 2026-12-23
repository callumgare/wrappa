import WrappaExtensionKit
import WrappaRuntime
import WrappaSyntax

/// A store as planned: the names the build and the launch use it by, and its folder and
/// lock as worked out (docs/building/planning.md § "Its schema" - `stores`).
public struct PlannedStore: Sendable, Hashable {
  /// The names it's used under, with their namespaces (`platform::sign-in`), sorted.
  public var names: [String]
  /// Its store key, lower-cased.
  public var key: String
  public var retention: StoreRetention
  public var sharedBy: StoreSharing
  /// Its lock, as the lock's key and sharing; nil without one.
  public var lock: StoreLockKey?
  /// Whether the launch reads it, so the launcher makes, checks and locks it; false for
  /// one only the build uses or only `APP --store` names
  /// (docs/building/planning.md § "Its schema" - `stores[].launch`).
  public var launch: Bool = false

  var json: JSONValue {
    [
      "names": .array(names.map(JSONValue.string)), "key": .string(key),
      "retention": .string(retention.rawValue), "shared-by": .string(sharedBy.rawValue),
      "lock": lock.map { ["key": .string($0.key), "shared-by": .string($0.sharedBy.rawValue)] }
        ?? .null,
      "launch": .bool(launch),
    ]
  }

  /// What decides its folder: its retention, sharing and key
  /// (docs/wrapp/instructions/store.md § "STORE" - two declarations of one store).
  var folder: StoreFolder { StoreFolder(retention: retention, sharedBy: sharedBy, key: key) }
}

/// What decides a store's folder.
struct StoreFolder: Hashable {
  var retention: StoreRetention
  var sharedBy: StoreSharing
  var key: String
}

/// A `STORE` (or `RETURN STORE`) along the run order.
struct DeclaredStore {
  var name: String
  var file: Int
  var at: SourceLocation
  var retention: StoreRetention
  var sharedBy: StoreSharing
  /// Its key, lower-cased; nil when it isn't known (`lint` without an input).
  var key: String?
  /// Whether `--key` was given.
  var keyGiven: Bool
  /// Its lock; nil without one. Unknown when its key isn't known.
  var lock: StoreLockKey?
  var lockKnown = true
  /// Its place in the order stores are first declared.
  var order: Int

  var folder: StoreFolder? {
    key.map { StoreFolder(retention: retention, sharedBy: sharedBy, key: $0) }
  }
}

/// The stores and locks planning has found.
struct StorePlanning {
  var declared: [DeclID: DeclaredStore] = [:]
  var locks: [DeclID: StoreLockKey?] = [:]
  /// The first declaration of each folder.
  var byFolder: [StoreFolder: DeclID] = [:]
  /// The stores used, by folder: the names they're used under.
  var used: [StoreFolder: Set<String>] = [:]
  /// The stores the launch reads (docs/wrapp/stores.md § "At launch").
  var readByLaunch: Set<StoreFolder> = []
  var next = 0
  /// A store a custom instruction's body returns, by the expansion returning it.
  var returned: [Int: NameEntry] = [:]
}

// `STORE`, `LOCK` and `RETURN STORE` along the run order, and the stores steps reach.
// - docs/wrapp/stores.md § "What a build may reach"
// - docs/wrapp/instructions/store.md § "STORE", docs/wrapp/instructions/lock.md § "LOCK"
extension Planning {
  /// `STORE <name> …`: declared for what's below it.
  mutating func planStore(_ node: BoundStatement) {
    guard let name = Self.name(of: node.syntax) else { return }
    if isDeclared("store", name) {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "store.\(name) is declared already: a STORE is declared once",
          location: node.syntax.location))
      return
    }
    if declaresInLoop("STORE", at: node.syntax.location) { return }
    let id = declID(node.syntax.location)
    declareStore(name, node.syntax, id: id)
    scope.names[NameKey.value([], "store", name)] = NameEntry(id: id)
  }

  /// `RETURN STORE …` in a custom instruction's body: declared where the use's `AS` names
  /// it (docs/wrapp/instructions/return.md § "RETURN").
  mutating func planReturnedStore(_ node: BoundStatement) {
    let id = declID(node.syntax.location)
    // Its name is the caller's, given when the use's expansion ends; until then it's the
    // keyword's, for messages.
    declareStore("STORE", node.syntax, id: id, returned: true)
    stores.returned[expansion.id] = NameEntry(id: id)
  }

  /// `LOCK <name> …` (docs/wrapp/instructions/lock.md § "LOCK").
  mutating func planLock(_ node: BoundStatement) {
    guard let name = Self.name(of: node.syntax) else { return }
    if isDeclared("lock", name) {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "lock.\(name) is declared already: a LOCK is declared once",
          location: node.syntax.location))
      return
    }
    let options = KindOptions(node.syntax)
    if keylessReturnedLock(name, options, at: node.syntax) { return }
    let sharedBy = sharing(options)
    let key = storeKey(
      options, name: name, sharedBy: sharedBy, what: "LOCK \(name)", at: node.syntax.location)
    let id = declID(node.syntax.location)
    stores.locks[id] = key.key.map { StoreLockKey(key: $0, sharedBy: sharedBy) }
    scope.names[NameKey.value([], "lock", name)] = NameEntry(id: id)
  }

  private mutating func sharing(_ options: KindOptions) -> StoreSharing {
    guard let option = options["shared-by"],
      case .string(let text)? = optionValue(option, Schema.text.oneOf(["app-bundle-id", "key"]))
    else { return .appBundleID }
    return StoreSharing(rawValue: text) ?? .appBundleID
  }

  /// A store's or lock's key: given, or its name when it's shared by app; checked, and
  /// lower-cased. Nil when it isn't known or is wrong, which is reported.
  private mutating func storeKey(
    _ options: KindOptions, name: String, sharedBy: StoreSharing, what: String,
    at location: SourceLocation
  ) -> (key: String?, given: Bool) {
    guard let option = options["key"] else {
      if sharedBy == .key {
        problems.append(
          Problem(
            check: "store-key-needed",
            message: "\(what) is shared by key, so it gives its --key: a key chosen on purpose "
              + "is what apps share it by", location: location))
        return (nil, false)
      }
      return (StoreKey.onDisk(name), false)
    }
    // docs/wrapp/instructions/store.md § "STORE" - known when the build is planned, never a state.
    let evaluated = optionEvaluated(option, .text)
    if case .reached = evaluated {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "\(what) --key: a store key is known when the build is planned, never a state",
          location: location))
      return (nil, true)
    }
    guard case .string(let key)? = optionValue(option, .text) else { return (nil, true) }
    if let problem = StoreKey.problem(key) {
      problems.append(
        Problem(
          check: "bad-store-key", message: "\(what) --key=\(key): \(problem)",
          location: location))
      return (nil, true)
    }
    // docs/wrapp/instructions/store.md § "STORE" - a key shared by key with no `.` warns: a
    // reverse-DNS key keeps two apps' from clashing by accident.
    if sharedBy == .key && !key.contains(".") {
      warnings.append(
        Problem(
          check: "store-key-no-dot",
          message: "\(what) --key=\(key) is shared by key and has no .: a reverse-DNS key "
            + "(com.example.\(key)) keeps apps that don't mean to share it apart",
          location: location))
    }
    return (StoreKey.onDisk(key), true)
  }

  private mutating func declareStore(
    _ name: String, _ node: Node, id: DeclID, returned: Bool = false
  ) {
    let options = KindOptions(node)
    let what = returned ? "RETURN STORE" : "STORE \(name)"
    var retention = StoreRetention.keep
    if let option = options["retention"],
      case .string(let text)? = optionValue(
        option, Schema.text.oneOf(["keep", "cache", "session"]))
    {
      retention = StoreRetention(rawValue: text) ?? .keep
    }
    let sharedBy = sharing(options)
    if returned && options["key"] == nil {
      problems.append(
        Problem(
          check: "store-key-needed",
          message: "RETURN STORE gives its --key: the caller's AS name is only its name in the "
            + "caller's file", location: node.location))
    }
    var (key, given) = storeKey(
      options, name: name, sharedBy: sharedBy, what: what, at: node.location)
    if returned && !given { key = nil }
    // docs/wrapp/instructions/store.md § "STORE" - lint warns about one with no --key, naming
    // the key it falls back to, unless it's a session store.
    if !returned && !given && sharedBy == .appBundleID && retention != .session {
      warnings.append(
        Problem(
          check: "store-no-key",
          message: "\(what) has no --key, so its key is its name, \(StoreKey.onDisk(name)): "
            + "give it a --key of its own, such as <app id>.\(name), so a store renamed in the "
            + ".wap file keeps its data", location: node.location))
    }
    // docs/wrapp/instructions/store.md § "STORE" - a session store can't be shared by key.
    if retention == .session && sharedBy == .key {
      problems.append(
        Problem(
          check: "session-shared-by-key",
          message: "\(what) is a session store, which is never shared by key: only its own "
            + "build or launch reaches it", location: node.location))
      key = nil
    }
    var store = DeclaredStore(
      name: name, file: scope.file, at: node.location, retention: retention, sharedBy: sharedBy,
      key: key, keyGiven: given, order: stores.next)
    stores.next += 1
    if let option = options["exclusive"] {
      switch option.value {
      case nil:
        store.lock = key.map { StoreLockKey(key: $0, sharedBy: sharedBy) }
        store.lockKnown = key != nil
      case .word(let word)?:
        namedLock(word.literal, of: &store, what: what, at: option.location)
      case .expression?:
        problems.append(
          Problem(
            check: "wrong-kind", message: "\(what) --exclusive names a LOCK, written bare",
            location: option.location))
        store.lockKnown = false
      }
    }
    stores.declared[id] = store
    checkOneStore(store, id: id)
  }

  /// `--exclusive=<lock>`: the `LOCK` it names, which must be declared, written bare, and
  /// shared by key if the store is (docs/wrapp/instructions/store.md § "STORE").
  private mutating func namedLock(
    _ written: String?, of store: inout DeclaredStore, what: String, at location: SourceLocation
  ) {
    guard let lockName = written else {
      problems.append(
        Problem(
          check: "wrong-kind", message: "\(what) --exclusive names a LOCK, written bare",
          location: location))
      store.lockKnown = false
      return
    }
    let lockID = checkedDeclaration(lockName, "lock", at: location)
    guard let lockID, let lock = stores.locks[lockID] else {
      if lockID == nil {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: "\(what) --exclusive=\(lockName): no LOCK \(lockName) is declared here",
            location: location))
      }
      store.lockKnown = false
      return
    }
    if store.sharedBy == .key, lock?.sharedBy == .appBundleID {
      reportLockSharedDifferently(what, lockName, at: location)
      store.lockKnown = false
      return
    }
    store.lock = lock
    store.lockKnown = lock != nil
  }

  /// docs/wrapp/instructions/lock.md § "LOCK" - a store shared by key has a lock
  /// shared by key, as every app's declaration shares its one link.
  private mutating func reportLockSharedDifferently(
    _ what: String, _ lockName: String, at location: SourceLocation
  ) {
    problems.append(
      Problem(
        check: "lock-shared-differently",
        message: "\(what) is shared by key, so its lock is shared by key too: "
          + "--exclusive=\(lockName) names a LOCK shared by app-bundle-id, which would be "
          + "each app's own, but every app's declaration reaches this store's one link",
        location: location))
  }

  /// docs/wrapp/instructions/store.md § "STORE" - two declarations landing on one folder are one
  /// store if they declare it the same way, and fail the plan, naming both, if they
  /// don't; `lint` warns about two from different files unless both give `--key`.
  private mutating func checkOneStore(_ store: DeclaredStore, id: DeclID) {
    guard let folder = store.folder, store.lockKnown else { return }
    guard let firstID = stores.byFolder[folder], let first = stores.declared[firstID] else {
      stores.byFolder[folder] = id
      return
    }
    guard firstID != id else { return }
    let firstPlace = "\(first.name) (\(first.at.file):\(first.at.line))"
    if first.lockKnown && first.lock != store.lock {
      let lockText = { (lock: StoreLockKey?) in
        lock.map { "the lock \($0.key), shared by \($0.sharedBy.rawValue)" } ?? "no lock"
      }
      problems.append(
        Problem(
          check: "store-declared-differently",
          message: "the stores \(firstPlace) and \(store.name) are one store, \(folder.key) "
            + "(\(folder.retention.rawValue), shared by \(folder.sharedBy.rawValue)), declared "
            + "differently: \(first.name) has \(lockText(first.lock)) and \(store.name) has "
            + "\(lockText(store.lock))", location: store.at))
    } else if first.file != store.file && !(first.keyGiven && store.keyGiven) {
      warnings.append(
        Problem(
          check: "store-in-two-files",
          message: "\(store.name) is the same store as \(firstPlace), declared in another file: "
            + "give both a --key to show they're meant to share it", location: store.at))
    }
  }

  /// The store a step names, as written (`downloads`, `platform::sign-in`), with what
  /// the build may reach of it: a kept store never
  /// (docs/wrapp/stores.md § "What a build may reach" - a build never reaches a kept store).
  /// Recorded as used; nil when it's reported.
  mutating func buildStore(_ written: String, at location: SourceLocation) -> PlannedStore? {
    guard let (store, _) = resolveStore(written, at: location) else { return nil }
    if store.retention == .keep {
      problems.append(
        Problem(
          check: "kept-store-in-build",
          message: "\(written) is a kept store, which a build never reaches: what's kept is the "
            + "person's, and a launch seeds it; a build's own data goes in a cache or session "
            + "store", location: location))
      return nil
    }
    return recordUse(store, as: written)
  }

  /// A declared store by its name as written; nil when it's not declared, reported.
  mutating func resolveStore(_ written: String, at location: SourceLocation) -> (
    DeclaredStore, DeclID
  )? {
    let parts = written.components(separatedBy: "::")
    let modules = Array(parts.dropLast())
    guard let id = checkedDeclaration(written, "store", at: location) else {
      if !Self.throughUnread(modules, in: scope.names) {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: "no store \(written) is declared here: a store is a STORE above where it's "
              + "used, a module's named through the module's name", location: location))
      }
      return nil
    }
    guard let store = stores.declared[id] else { return nil }
    return (store, id)
  }

  /// Records a store's use, under the name it's used by; nil when its key isn't known.
  mutating func recordUse(_ store: DeclaredStore, as written: String) -> PlannedStore? {
    guard let folder = store.folder, store.lockKnown else { return nil }
    // As the launch knows it: a param's by the name it was given, a returned one's by the
    // caller's (docs/wrapp/instructions/return.md § "RETURN").
    let parts = written.components(separatedBy: "::")
    let name = scope.launchName(
      Lookup(modules: Array(parts.dropLast()), namespace: "store", name: parts.last!, path: []))
    stores.used[folder, default: []].insert(name)
    return PlannedStore(
      names: [name], key: folder.key, retention: store.retention,
      sharedBy: store.sharedBy, lock: store.lock)
  }

  /// The plan's `stores`: those used, each once, in the order first declared, each with
  /// the names it's used under, sorted.
  var plannedStores: [PlannedStore] {
    var found: [(order: Int, store: PlannedStore)] = []
    for (folder, names) in stores.used {
      guard let id = stores.byFolder[folder], let first = stores.declared[id] else { continue }
      found.append(
        (
          first.order,
          PlannedStore(
            names: names.sorted(), key: folder.key, retention: folder.retention,
            sharedBy: folder.sharedBy, lock: first.lock,
            launch: stores.readByLaunch.contains(folder))
        ))
    }
    return found.sorted { $0.order < $1.order }.map(\.store)
  }
}
