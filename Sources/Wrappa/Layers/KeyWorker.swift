import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

/// A layer key: the SHA-256, in hex, of its inputs' JSON, keys sorted, no whitespace
/// (docs/building/what-builds-keep.md § "Layers" - every step has a key).
enum LayerKey {
  static func of(_ inputs: JSONValue) -> String {
    SourceHashing.hex(Data(inputs.jsonText.utf8))
  }

  /// The key a stage built from nothing starts from: an empty tree's.
  static let emptyTree = of(["tree": "empty"])

  /// The key a stage built `FROM <path>` starts from: the folder's fingerprint.
  static func folder(_ fingerprint: String) -> String {
    of(["tree": ["folder": .string(fingerprint)]])
  }

  /// The layer kept at a stage's end with something alive at its last step, stopped there.
  static func stageEnd(_ last: String) -> String { of(["stage-end": .string(last)]) }

  /// The build's end layer, after its end steps (docs/building/what-builds-keep.md § "Layers").
  static func buildEnd(_ last: String) -> String { of(["build-end": .string(last)]) }
}

/// A download no checksum pins, fetched while looking for a layer: the file the step adds,
/// and its hash (docs/building/what-builds-keep.md § "What a source adds to a key").
typealias Fetched = Prefetched

/// The nodes a stage runs, and their keys: a stage's in the plan, or the build's end steps
/// at the index after the last stage.
struct StageKeys {
  /// The key its first step's parent is: an empty tree's, a folder's, or its `FROM`
  /// stage's last; nil when that isn't known yet.
  var base: String?
  /// Its nodes, steps and `MOUNT`s, in order.
  var nodes: [PlannedStatement]
  /// Each node's inputs and key; a `MOUNT` has inputs (what a step beside it holds of it)
  /// but no key. Nil where it isn't known yet.
  var inputs: [JSONValue?]
  var keys: [String?]
  /// Each node's programs, interpreters found.
  var programs: [[ResolvedProgram]?]

  /// The key before node `index`: the last step's before it, or the base.
  func key(before index: Int) -> String? {
    var position = index - 1
    while position >= 0 {
      if nodes[position].isStep { return keys[position] }
      position -= 1
    }
    return base
  }

  /// The key after its last node.
  var last: String? { key(before: nodes.count) }
}

/// Works out a plan's layer keys, from every input the docs list
/// (docs/building/what-builds-keep.md § "Layers", § "What a source adds to a key",
/// § "A script's interpreter"). Keys are worked out forward, as far as each is known when
/// planned; the builder works out the rest as it reaches each step. Used by one task.
final class KeyWorker {
  let plan: Plan
  let hashing: SourceHashing
  let interpreters: InterpreterRecord
  let layers: LayerStore
  let roots: Roots
  let resolver: ProgramResolver
  /// Fetches a download no checksum pins, returning nil for one the build may not request
  /// (the step refuses it); nil when planning, which fetches nothing.
  let fetch: ((String) async throws -> Fetched?)?
  /// The build's id, for its session stores.
  let session: String?
  /// The allowed paths a `RUN` may read, real, each hashed into its key; and
  /// what's left out of their hashes, besides the apps wrappa built and those being
  /// staged: the `.wap` files the plan was read from, the app being built, wrappa's caches
  /// and the inputs' paths (docs/building/what-builds-keep.md § "What a source adds to a key").
  let allowed: [String]
  let leavingOut: Set<String>
  /// Whether a layer's tree is read for a script's interpreter: not with the cache off.
  let readsLayers: Bool

  /// What's fetched, by URL.
  var fetched: [String: Fetched] = [:]
  /// What failed to be fetched, by URL: never fetched again, the step failing as it did.
  var failed: [String: any Error] = [:]
  /// Each stage's keys, by its place in the plan; the end steps' at `plan.stages.count`.
  var stages: [Int: StageKeys] = [:]
  /// What a mount in place holds of a step's key, by where its `MOUNT`, or its
  /// `RUN --detach`, is.
  var mounts: [String: JSONValue] = [:]
  /// The stores a step before each node mounts writable, by stage and node: a step
  /// reaching one has its key worked out when reached (G3).
  var writtenBefore: [Int: [Set<String>]] = [:]
  var written: Set<String> = []
  /// What each node's tree has from a file of the Mac's an `ADD` put there with nothing
  /// since, by its path in the app: where a script's interpreter can be read.
  var addedBefore: [Int: [[String: URL]]] = [:]
  /// The keys that hold this build's own session, directly or through a key before them:
  /// a step that writes a session store, and every key that builds on one. None is ever
  /// restored, as none is ever worked out again, so none is kept
  /// (docs/building/what-builds-keep.md § "Layers" - a step that writes a session store).
  var perBuild: Set<String> = []
  /// The allowed paths' entries, worked out once.
  private var allowedEntries: [JSONValue]?

  /// - Parameters:
  ///   - writesCaches: whether hashes and interpreters found are recorded, beside the
  ///     layer cache: by a build keeping layers, never by a plan or with the cache off.
  init(
    plan: Plan, caches: URL, roots: Roots, resolver: ProgramResolver, session: String? = nil,
    allowed: [String] = [], leavingOut: Set<String> = [], writesCaches: Bool = false,
    readsLayers: Bool = true, fetch: ((String) async throws -> Fetched?)? = nil
  ) {
    self.plan = plan
    layers = LayerStore(root: caches.appending(path: "layers", directoryHint: .isDirectory))
    hashing = SourceHashing(
      cache: caches.appending(path: "hashes", directoryHint: .isDirectory), writes: writesCaches)
    interpreters = InterpreterRecord(
      folder: caches.appending(path: "layers-interpreters", directoryHint: .isDirectory),
      writes: writesCaches)
    self.roots = roots
    self.resolver = resolver
    self.session = session
    self.allowed = allowed
    self.leavingOut = leavingOut
    self.readsLayers = readsLayers
    self.fetch = fetch
  }

  /// The allowed paths' entries in a `RUN`'s key: each one's hash, as a
  /// command may read anything they allow.
  /// docs/building/what-builds-keep.md § "What a source adds to a key"
  func allowedPaths() -> [JSONValue] {
    if let allowedEntries { return allowedEntries }
    let found: [JSONValue] = allowed.sorted().map { path in
      let hash = hashing.allowedHash(URL(fileURLWithPath: path), leavingOut: leavingOut)
      return ["path": .string(path), "allowed": true, "sha256": .string(hash)]
    }
    allowedEntries = found
    return found
  }

  /// Notes a key that holds this build's session, and the layers made from it.
  func notePerBuild(_ key: String) {
    perBuild.formUnion([key, LayerKey.stageEnd(key), LayerKey.buildEnd(key)])
  }

  /// Whether a node's inputs hold this build's session: its own, or a key that does.
  func holdsSession(_ inputs: JSONValue) -> Bool {
    switch inputs {
    case .string(let text): return text == session || perBuild.contains(text)
    case .array(let items): return items.contains { holdsSession($0) }
    case .object(let fields): return fields.values.contains { holdsSession($0) }
    default: return false
    }
  }

  /// The end steps' place among the stages.
  var endIndex: Int { plan.stages.count }

  /// The build's end layer's key, when the target's last step's and every end step's are
  /// known.
  var endLayer: String? { stages[endIndex]?.last.map(LayerKey.buildEnd) }

  // MARK: The plan

  /// Works out every key known before anything runs, in the run order.
  func workOut() async {
    for index in plan.stages.indices { await stage(index) }
    await stage(endIndex)
  }

  /// A stage's keys, its `FROM` stage's first.
  @discardableResult
  func stage(_ index: Int) async -> StageKeys {
    if let known = stages[index] { return known }
    let nodes =
      index == endIndex
      ? plan.buildEnd.flatMap(\.executed) : plan.stages[index].steps.flatMap(\.executed)
    var base: String?
    if index == endIndex {
      if let target = plan.stages.indices.last { base = await stage(target).last }
    } else {
      switch plan.stages[index].from {
      case nil: base = LayerKey.emptyTree
      case .path(let path)?:
        base = (try? hashing.fingerprint(URL(fileURLWithPath: path))).map(LayerKey.folder)
      case .stage(let parent)?:
        if let parentIndex = plan.stages.firstIndex(where: { $0.name == parent }) {
          base = await stage(parentIndex).last
        }
      }
    }
    var keys = StageKeys(
      base: base, nodes: nodes, inputs: Array(repeating: nil, count: nodes.count),
      keys: Array(repeating: nil, count: nodes.count),
      programs: nodes.map(\.programs))
    stages[index] = keys
    var writtenHere: [Set<String>] = []
    var addedHere: [[String: URL]] = []
    var added: [String: URL] = [:]
    for (position, node) in nodes.enumerated() {
      // A stage a step reads from is worked out first, in the run order.
      for needed in node.stagesNeeded {
        if let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) {
          await stage(neededIndex)
        }
      }
      writtenHere.append(written)
      addedHere.append(added)
      stages[index] = keys
      writtenBefore[index] = writtenHere
      addedBefore[index] = addedHere
      if let parent = keys.key(before: position) {
        let (inputs, programs) = await self.inputs(
          index, position, parent: parent, contents: nil)
        keys.inputs[position] = inputs
        if let programs { keys.programs[position] = programs }
        if node.isStep { keys.keys[position] = key(of: inputs) }
      }
      written.formUnion(writable(node))
      added = node.keyword == "ADD" ? addedFiles(node, to: added) : [:]
    }
    stages[index] = keys
    return keys
  }

  /// Works out a node's key again as the build reaches it, in the tree it runs in, and
  /// the keys after it that are known now. Returns its key.
  @discardableResult
  func reach(_ index: Int, _ position: Int, contents: URL) async -> String? {
    guard var keys = stages[index], let parent = keys.key(before: position) else { return nil }
    let (inputs, programs) = await self.inputs(
      index, position, parent: parent, contents: contents)
    keys.inputs[position] = inputs
    if let programs { keys.programs[position] = programs }
    keys.keys[position] = keys.nodes[position].isStep ? key(of: inputs) : nil
    // Those after it, as when planned, from what's known now.
    for later in keys.nodes.indices.dropFirst(position + 1) {
      guard let before = keys.key(before: later) else {
        keys.inputs[later] = nil
        keys.keys[later] = nil
        continue
      }
      stages[index] = keys
      let (inputs, programs) = await self.inputs(index, later, parent: before, contents: nil)
      keys.inputs[later] = inputs
      if let programs { keys.programs[later] = programs }
      keys.keys[later] = keys.nodes[later].isStep ? key(of: inputs) : nil
    }
    stages[index] = keys
    return keys.keys[position]
  }

  /// A step's key from its inputs, noted when it holds this build's session.
  private func key(of inputs: JSONValue?) -> String? {
    guard let inputs else { return nil }
    let key = LayerKey.of(inputs)
    if session != nil && holdsSession(inputs) { notePerBuild(key) }
    return key
  }

  /// The end steps' keys, worked out again from the target's as it's been built.
  func workOutEnd() async -> StageKeys {
    stages[endIndex] = nil
    return await stage(endIndex)
  }

  /// Puts the keys in the plan: each step's `key`, and a script's interpreter where it was
  /// found (docs/formats/plan.md § "A step's run").
  func fill(_ plan: inout Plan) {
    for index in plan.stages.indices {
      guard let keys = stages[index] else { continue }
      var position = 0
      plan.stages[index].steps = plan.stages[index].steps.map {
        fill($0, keys, &position)
      }
    }
    if let keys = stages[endIndex] {
      var position = 0
      plan.buildEnd = plan.buildEnd.map { fill($0, keys, &position) }
    }
  }

  private func fill(_ step: PlannedStatement, _ keys: StageKeys, _ position: inout Int)
    -> PlannedStatement
  {
    var step = step
    if let inner = step.codeSteps {
      step.codeSteps = inner.map { fill($0, keys, &position) }
      return step
    }
    switch step.keyword {
    case "LAYER-HINT":
      step.body = step.body?.map { fill($0, keys, &position) }
    case "TRIGGER":
      break
    default:
      if step.isStep {
        step.keyed = true
        step.key = keys.keys[position]
      }
      if let programs = keys.programs[position] { step.programs = programs }
      position += 1
    }
    return step
  }
}
