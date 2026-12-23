import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// Estimates the disk space a build needs at least, by volume
/// (docs/building/planning.md § "The space it needs"):
///
/// - **counted**, on the build's volume (the layers'): what an `ADD` copies from another
///   volume, what an archive it unpacks lists, and a pinned download already in the
///   download cache cloned from another volume; a copy within one volume is a clone, and
///   costs nothing;
/// - **not counted, listed**: every other step that writes (`RUN`, `START`, `EDIT`, a
///   module's or a custom instruction), and an `ADD` from a store, of a download not
///   yet cached, or of an archive whose listing gives no sizes or that another stage makes;
/// - **restored**: a step a layer already kept covers costs nothing;
/// - **staging** on another volume than the build's needs the whole app, as far as it's
///   known: what's counted of the stages the app's tree is built from (the target and
///   those it's built `FROM`), and the size of the deepest layer restored along them.
struct SpaceEstimate {
  let plan: Plan
  let caches: URL
  let destination: URL?
  /// The folders the download cache looks in.
  let downloads: [URL]
  let layers: LayerStore

  /// The keywords that write nothing to the tree on their own.
  private static let writeNothing: Set<String> = [
    "STOP", "WAIT", "MOUNT", "UNMOUNT", "TRIGGER", "SET",
  ]

  func estimate() -> PlannedSpace {
    let build = Self.volume(of: caches)
    let staging = destination.map { Self.volume(of: $0.deletingLastPathComponent()) } ?? build
    var counted: Int64 = 0
    var unknown: [Int] = []
    // What each step counted writes, by its stage and place in it, for staging's share.
    var written: [Int: [(position: Int, bytes: Int64)]] = [:]
    let restored = restoredThrough()
    for (offset, run) in plan.runOrder.enumerated() {
      if let through = restored[run.stage], run.position <= through.position { continue }
      let step = run.step
      if Self.writeNothing.contains(step.keyword) { continue }
      if step.keyword == "ADD", let size = added(step, buildVolume: build) {
        counted += size
        written[run.stage, default: []].append((run.position, size))
      } else {
        unknown.append(offset + 1)
      }
    }
    // The target's tree is what an ON BUILD END's steps change, whichever stage has it.
    for (offset, step) in plan.endSteps.enumerated()
    where !Self.writeNothing.contains(step.keyword) {
      if step.keyword == "ADD", let size = added(step, buildVolume: build) {
        counted += size
        written[plan.stages.count - 1, default: []].append((Int.max, size))
      } else {
        unknown.append(plan.runOrder.count + offset + 1)
      }
    }
    var volumes = [
      PlannedSpace.Volume(name: build.name, path: build.path, purpose: "build", atLeast: counted)
    ]
    if staging.path != build.path {
      volumes.append(
        .init(
          name: staging.name, path: staging.path, purpose: "staging",
          atLeast: stagingNeeds(written: written, restored: restored)))
    }
    return PlannedSpace(volumes: volumes, unknown: unknown)
  }

  /// What staging on another volume needs at least: the app, which is the target's tree,
  /// so only what reaches it, the target stage's steps and those of the stages it's
  /// built `FROM`, never a stage only copied from or not reached. The deepest layer kept
  /// along that line is restored whole, its recorded size, and what's counted after it
  /// is added.
  private func stagingNeeds(
    written: [Int: [(position: Int, bytes: Int64)]],
    restored: [Int: (position: Int, size: Int64)]
  ) -> Int64 {
    guard var stage = plan.stages.indices.last else { return 0 }
    // The target, then each stage it's built FROM, nearest first.
    var line: [Int] = []
    while !line.contains(stage) {
      line.append(stage)
      guard case .stage(let parent)? = plan.stages[stage].from,
        let found = plan.stages.firstIndex(where: { $0.name == parent })
      else { break }
      stage = found
    }
    var needs: Int64 = 0
    for stage in line {
      needs += (written[stage] ?? []).map(\.bytes).reduce(0, +)
      // A layer kept here holds this stage's tree so far, and every stage's above it.
      if let through = restored[stage] {
        return needs + through.size
      }
    }
    return needs
  }

  /// For each stage, the last step a kept layer covers, and that layer's size.
  private func restoredThrough() -> [Int: (position: Int, size: Int64)] {
    var found: [Int: (position: Int, size: Int64)] = [:]
    for run in plan.runOrder {
      guard let key = run.step.key, layers.has(key) else { continue }
      let size = layers.record(key)?["size"]?.numberValue.map { Int64($0) } ?? 0
      found[run.stage] = (run.position, size)
    }
    return found
  }

  /// What an `ADD` writes that's counted, or nil when it can't be: a download not yet
  /// cached, or an archive whose listing doesn't give its sizes.
  private func added(_ step: PlannedStatement, buildVolume: Volume) -> Int64? {
    guard let source = step.arguments.first?.stringValue else { return nil }
    let unpacks = step.options.contains { $0.name == "unpack" }
    let file: URL
    if source.hasPrefix("/") {
      file = URL(fileURLWithPath: source)
    } else if source.hasPrefix("stage://") {
      // A clone of another stage's tree, on the same volume; an archive in it isn't built yet.
      return unpacks ? nil : 0
    } else if source.contains("://") {
      guard
        let checksum = step.options.first(where: { $0.name == "checksum" })?.value?.stringValue
          .flatMap({ Checksum($0) }),
        let cached = downloads.map({ $0.appending(path: checksum.sha256) }).first(where: {
          FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
        })
      else { return nil }
      file = cached
    } else {
      return nil
    }
    if unpacks { return Unpacker.listedSize(of: file) }
    // A copy within one volume is a clone, and costs nothing until it's changed.
    guard Self.volume(of: file).path != buildVolume.path else { return 0 }
    return Self.size(of: file)
  }

  /// A file's size, or a folder's files' sizes added up.
  static func size(of url: URL) -> Int64 {
    var isFolder: ObjCBool = false
    guard
      FileManager.default.fileExists(
        atPath: url.path(percentEncoded: false), isDirectory: &isFolder)
    else { return 0 }
    if !isFolder.boolValue {
      return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
    return LayerStore.size(of: url)
  }

  /// A volume: its name and where it's mounted.
  struct Volume: Equatable {
    var name: String
    var path: String
  }

  /// The volume a path is on, or would be: its nearest folder that's there.
  static func volume(of url: URL) -> Volume {
    var existing = url
    while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)),
      existing.pathComponents.count > 1
    {
      existing.deleteLastPathComponent()
    }
    let values = try? existing.resourceValues(forKeys: [.volumeNameKey, .volumeURLKey])
    let path = values?.volume?.path(percentEncoded: false) ?? "/"
    return Volume(
      name: values?.volumeName ?? path,
      path: path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path)
  }
}
