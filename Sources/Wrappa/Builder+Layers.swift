import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// The layer cache as a build uses it: keys worked out, layers restored and kept, misses
// explained (docs/building/layers.md).
extension Builder {
  /// What the build needs of the layer cache before its first stage: every key known
  /// before anything runs, a download no checksum pins fetched to work its key out
  /// (docs/building/layers.md § "What a source adds to a key" - what's only known once
  /// something is fetched is found while looking for a layer).
  func prepareLayers(work: URL) async throws -> BuiltStages {
    let downloads = work.appending(path: "fetched", directoryHint: .isDirectory)
    var access = try wrappa.planningRequest(request).access
    access.requests += plan.inputAccess.requests
    // docs/building/planning.md § "The run order" - what's downloaded while looking for a
    // layer is no run's, so it reports nothing.
    let downloader = makeDownloader(access: access, at: nil, run: nil, held: nil)
    let keys = wrappa.keyWorker(
      plan, request: request, session: buildID, building: true,
      fetch: { url in
        guard access.allowsRequest(url) else { return nil }
        let target = downloads.appending(
          path: "\(UUID().uuidString)/\(RequestURL.name(of: url) ?? "download")")
        try FileManager.default.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let got = try await downloader.download(
          url, checksum: nil, mirrors: [], to: target,
          scratch: downloads.appending(path: "scratch", directoryHint: .isDirectory))
        return Fetched(file: target, sha256: got.description)
      })
    await keys.workOut()
    let built = BuiltStages(keys: keys, store: wrappa.layerStore, plan: plan)
    built.slotBase = [
      "file": .string(
        Access.realPath(request.file).path(percentEncoded: false)),
      "target": plan.target.map(JSONValue.string) ?? .null,
    ]
    return built
  }

  /// The deepest layer a stage has kept, from `from` on, held so it isn't pruned: its
  /// end's (which covers every node), or the deepest step's whose key is known; nil with
  /// the cache off or none kept (docs/building/layers.md § "Build layers").
  func restorePoint(
    _ index: Int, keys: StageKeys, layout: StageLayout, built: BuiltStages, from: Int = 0
  ) throws -> (through: Int, lease: LayerLease)? {
    guard request.cache == .all, !keys.nodes.isEmpty else { return nil }
    if let last = keys.last, built.readByOthers.contains(index) || layout.owedAtEnd,
      layout.aliveAtEnd, let lease = try built.lease(LayerKey.stageEnd(last), cache: request.cache)
    {
      return (keys.nodes.count - 1, lease)
    }
    for position in keys.nodes.indices.reversed() where position >= from {
      guard keys.nodes[position].isStep, let key = keys.keys[position],
        let lease = try built.lease(key, cache: request.cache)
      else { continue }
      return (position, lease)
    }
    return nil
  }

  /// Restores a layer as a stage's app folder, between its `layer-restoring-*` events on
  /// `run` (docs/swift-api.md § "Runs reached and ended" - the restore itself is on the run
  /// of the step whose layer is restored). It's restored beside the folder, and swapped in
  /// with the folder there set aside, which is put back if the swap fails, so a restore
  /// that fails leaves the folder as it was: true when it was restored. One that fails is
  /// a warning, and the build runs the steps instead. A cancelled build throws once the
  /// restore has ended `cancelled`.
  /// docs/swift-api.md § "Runs reached and ended" - a restore that fails ends failed
  func restoreLayer(_ lease: LayerLease, to app: URL, built: BuiltStages, run: Int?)
    async throws -> Bool
  {
    let runJSON: JSONValue = run.map { .number(Double($0)) } ?? .null
    if run != nil { emit(.layerRestoringStarted, ["run": runJSON]) }
    let started = Date()
    func finished(_ outcome: String, error: (any Error)? = nil) {
      guard run != nil else { return }
      var fields: [String: JSONValue] = [
        "run": runJSON, "outcome": .string(outcome),
        "duration": .number(Date().timeIntervalSince(started)),
      ]
      if let error { fields["error"] = Self.errorJSON(Self.layerError(error)) }
      emit(.layerRestoringFinished, fields)
    }
    if Task.isCancelled {
      finished("cancelled")
      throw CancellationError()
    }
    let placed: LayerStore.Placed
    do {
      let (store, key) = (built.store, lease.key)
      placed = try await offThePool { try Self.swapIn(key, from: store, at: app) }
    } catch {
      finished("failed", error: error)
      let message =
        "the layer \(lease.key) couldn't be restored, so its steps run instead: \(error)"
      // On its run once that's reached: a restore covering more than one step comes before
      // its run's statement-reached.
      emit(
        .warning,
        BuildEvent.warningFields(
          message, at: nil, run: run.flatMap { cursor.isReached($0) ? $0 : nil }))
      wrappa.log(.warning, "layers", message, build: buildID)
      return false
    }
    if Task.isCancelled {
      finished("cancelled")
      throw CancellationError()
    }
    finished("succeeded")
    wrappa.log(.debug, "layers", "restored the layer \(lease.key)", build: buildID)
    if placed == .copied {
      wrappa.log(
        .notice, "layers",
        "the layer \(lease.key) is on another volume from the build, so it was copied, not cloned",
        build: buildID)
    }
    return true
  }

  /// A layer restored beside `app`, then put in its place: what's there is set aside
  /// first, removed once the layer is in place, and put back when it can't be, so a
  /// failure anywhere leaves `app` as it was.
  static func swapIn(_ key: String, from store: LayerStore, at app: URL) throws
    -> LayerStore.Placed
  {
    let manager = FileManager.default
    let folder = app.deletingLastPathComponent()
    let beside = folder.appending(
      path: ".restoring-\(UUID().uuidString)", directoryHint: .isDirectory)
    let aside = folder.appending(
      path: ".replaced-\(UUID().uuidString)", directoryHint: .isDirectory)
    var setAside = false
    do {
      let placed = try store.restore(key, to: beside)
      if manager.fileExists(atPath: app.path(percentEncoded: false)) {
        try manager.moveItem(at: app, to: aside)
        setAside = true
      }
      try manager.moveItem(at: beside, to: app)
      if setAside { try? AppTree.removeTree(aside) }
      return placed
    } catch {
      try? AppTree.removeTree(beside)
      if setAside {
        if manager.fileExists(atPath: app.path(percentEncoded: false)) {
          try? AppTree.removeTree(app)
        }
        try? manager.moveItem(at: aside, to: app)
      }
      throw error
    }
  }

  /// Keeps a stage's app folder as a layer, between its `layer-keeping-*` events on `run`,
  /// `after` naming the step whose result it holds when that's another
  /// (docs/swift-api.md § "Runs reached and ended"). One that can't be kept ends failed,
  /// and the build carries on: a cache only saves work. A cancelled build throws once the
  /// keep has ended `cancelled`.
  func keepLayer(
    _ app: URL, key: String, stage: String?, built: BuiltStages, run: Int?, after: Int? = nil
  ) async throws {
    // docs/building/layers.md § "Build layers" - a key holding this build's session is
    // never worked out again, so its layer would never be restored.
    guard !built.keys.perBuild.contains(key) else {
      wrappa.log(
        .debug, "layers",
        "no layer is kept for \(key): it builds on a step that writes a session store",
        build: buildID)
      return
    }
    var place: [String: JSONValue] = ["run": run.map { .number(Double($0)) } ?? .null]
    if let after, after != run { place["after"] = .number(Double(after)) }
    // A layer kept where there's no run to report it on is kept quietly.
    if run != nil { emit(.layerKeepingStarted, place) }
    let started = Date()
    func finished(_ outcome: String, error: (any Error)? = nil) {
      guard run != nil else { return }
      var fields = place
      fields["outcome"] = .string(outcome)
      fields["duration"] = .number(Date().timeIntervalSince(started))
      if let error { fields["error"] = Self.errorJSON(Self.layerError(error)) }
      emit(.layerKeepingFinished, fields)
    }
    if Task.isCancelled {
      finished("cancelled")
      throw CancellationError()
    }
    do {
      let record: JSONValue = [
        "stage": stage.map(JSONValue.string) ?? .null,
        "inputs": built.inputs(for: key) ?? .null, "wrappa": .string(Wrappa.version),
      ]
      let store = built.store
      let placed = try await offThePool { try store.keep(app, key: key, record: record) }
      wrappa.log(.debug, "layers", "kept the layer \(key)", build: buildID)
      if placed == .copied {
        wrappa.log(
          .notice, "layers", "the layer \(key) was copied, not cloned, as it's on another volume",
          build: buildID)
      }
    } catch {
      wrappa.log(.warning, "layers", "couldn't keep the layer \(key): \(error)", build: buildID)
      finished("failed", error: error)
      return
    }
    if Task.isCancelled {
      finished("cancelled")
      throw CancellationError()
    }
    finished("succeeded")
  }

  /// A layer's failure as an error an event carries.
  static func layerError(_ error: any Error) -> WrappaError {
    if let error = error as? WrappaError { return error }
    return WrappaError(code: .stepFailed, summary: "\(error)")
  }

  /// A `LAYER-HINT` not followed, as something's alive at its end: a warning at it, on its
  /// run, and logged (docs/building/layers.md § "Build layers" - logs the reason, as a
  /// warning event at the LAYER-HINT).
  func hintNotFollowed(at hint: SourceLocation, run: Int?) {
    let message =
      "the LAYER-HINT isn't followed: something is still alive at its end (a process started "
      + "or a mount in place), so its layer is kept at the first point after where nothing is"
    emit(
      .warning,
      BuildEvent.warningFields(
        message, at: hint, statement: run.flatMap { plan.run($0)?.statement }, run: run))
    wrappa.log(.notice, "layers", "\(hint.file):\(hint.line): \(message)", build: buildID)
  }

  /// A miss explained: which inputs differ from those last recorded for the same slot,
  /// each named, logged in the `layers` category.
  /// docs/building/layers.md § "Build layers" - every layer keeps its key's inputs, so a
  /// miss is explained
  func explainMiss(
    _ planned: PlannedStatement, step: BuildStep, key: String?, inputs: JSONValue?,
    built: BuiltStages
  ) {
    if let session = inputs?["session"], session != .null {
      wrappa.log(
        .info, "layers",
        "\(step.label) (\(planned.at.file):\(planned.at.line)) runs on every build: it writes a "
          + "session store, which is new with each build", build: buildID)
      return
    }
    guard let key, let inputs, let last = built.store.slot(built.slot(planned, stage: step.stage)),
      let lastKey = last["key"]?.stringValue, lastKey != key, let before = last["inputs"]
    else { return }
    let differences = Self.differences(before, inputs, naming: inputName(of:))
    wrappa.log(
      .info, "layers",
      "\(step.label) (\(planned.at.file):\(planned.at.line)) has no layer: since it was last "
        + "built, \(differences.isEmpty ? "its key" : differences.joined(separator: "; ")) changed",
      build: buildID)
  }

  /// The input whose path gives a path, or that's in it, as `the input <name>`.
  /// docs/building/layers.md § "Build layers" - a miss names an input by its name
  func inputName(of path: String) -> String? {
    for (name, value) in plan.inputs.sorted(by: { $0.key < $1.key }) {
      guard let given = value.stringValue, given.hasPrefix("/") else { continue }
      let folder = given.hasSuffix("/") ? given : given + "/"
      if path == given || path.hasPrefix(folder) { return "the input \(name)" }
    }
    return nil
  }

  /// The inputs that differ between two of a step's keys, each named: a source by its
  /// path, or an input's by the input's name (`naming`), a store by its key, a program by
  /// its path.
  static func differences(
    _ before: JSONValue, _ after: JSONValue, naming: (String) -> String? = { _ in nil }
  ) -> [String] {
    let names: [String: String] = [
      "parent": "the step before it", "node": "its text", "revision": "wrappa's revision",
      "alive": "what's alive beside it", "path": "its PATH", "unpacker": "its unpacker",
    ]
    var found: [String] = []
    for field in [
      "parent", "node", "revision", "alive", "sources", "stores", "programs", "path", "unpacker",
    ]
    where before[field] != after[field] {
      switch field {
      case "sources", "stores", "programs":
        let old = before[field]?.arrayValue ?? []
        let new = after[field]?.arrayValue ?? []
        let changed = (new.filter { !old.contains($0) } + old.filter { !new.contains($0) })
          .map { entry in
            entry["path"]?.stringValue.map { naming($0) ?? $0 } ?? entry["download"]?.stringValue
              ?? entry["stage"]?.stringValue.map { "stage://\($0)" } ?? entry["key"]?.stringValue
              ?? entry.jsonText
          }
        var unique: [String] = []
        for name in changed where !unique.contains(name) { unique.append(name) }
        let what = ["sources": "its source", "stores": "its store", "programs": "its program"][
          field]!
        found.append("\(what) \(unique.joined(separator: ", "))")
      default:
        found.append(names[field] ?? field)
      }
    }
    return found
  }

  /// A symlink that leads out of the app fails the build, as signing would refuse it,
  /// checked wherever a layer could be kept and as the app is finished; a link inside the
  /// app is fine (docs/cli.md § "Signing"). The failure names the link, and the steps
  /// since the last check.
  func checkLinks(in app: URL, since steps: [String] = []) throws {
    let tree = AppTree(contents: app.appending(path: "Contents", directoryHint: .isDirectory))
    guard
      let enumerator = FileManager.default.enumerator(
        at: app, includingPropertiesForKeys: [.isSymbolicLinkKey])
    else { return }
    for case let url as URL in enumerator {
      guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true,
        let destination = try? FileManager.default.destinationOfSymbolicLink(
          atPath: url.path(percentEncoded: false))
      else { continue }
      let target =
        destination.hasPrefix("/")
        ? URL(fileURLWithPath: destination)
        : url.deletingLastPathComponent().appending(path: destination)
      let base = app.appending(path: "Contents").path(percentEncoded: false)
      let path = url.path(percentEncoded: false)
      let relative =
        path.hasPrefix(base + "/")
        ? String(path.dropFirst(base.count + 1))
        : String(path.dropFirst(app.path(percentEncoded: false).count))
      do {
        _ = try tree.placeable(Access.realPath(target))
      } catch {
        let made =
          steps.isEmpty ? "" : " (made since the last check, by \(steps.joined(separator: ", ")))"
        throw WrappaError(
          code: .linkOutOfApp,
          summary: "the link \(relative) leads out of the app, to \(destination)\(made)",
          path: relative)
      }
    }
  }
}
