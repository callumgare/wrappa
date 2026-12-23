import CryptoKit
import Darwin
import Foundation
import WrappaExtensionKit

// What the layer cache keeps of earlier builds besides their layers: the run keys they
// reached, and the record of the step after each key (docs/building/what-builds-keep.md
// § "Statements unchanged since an earlier build", § "Why a step ran").
extension LayerStore {
  /// Whether an earlier build reached a statement worked out while planning by this run
  /// key (docs/internals/building.md § "The record of run keys").
  package func reachedRun(_ key: String) -> Bool {
    FileManager.default.fileExists(atPath: runFile(key).path(percentEncoded: false))
  }

  /// Every run key an earlier build reached, as the record holds them now.
  package func reachedRuns() -> Set<String> {
    let folder = root.appending(path: "runs", directoryHint: .isDirectory)
    return Set(
      (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
        ?? [])
  }

  /// Records a run key as reached now: its file made, or its modification time moved on.
  package func noteRun(_ key: String) {
    let path = runFile(key).path(percentEncoded: false)
    if utimes(path, nil) == 0 { return }
    try? FileManager.default.createDirectory(
      at: runFile(key).deletingLastPathComponent(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: path, contents: nil)
  }

  private func runFile(_ key: String) -> URL { root.appending(path: "runs/\(key)") }

  /// Whether a build of this `.wap` file and target has recorded a step, to compare with
  /// (docs/building/what-builds-keep.md § "Why a step ran" - nothing to compare with).
  package func hasStepRecords(_ build: JSONValue) -> Bool {
    FileManager.default.fileExists(atPath: stepFolder(build).path(percentEncoded: false))
  }

  /// The record of the step after a key, for this `.wap` file and target, and the stage
  /// (docs/internals/building.md § "The record of the step after each key").
  package func stepRecord(_ build: JSONValue, stage: String?, before: String) -> JSONValue? {
    guard let data = try? Data(contentsOf: stepFile(build, stage: stage, before: before))
    else { return nil }
    return try? JSONDecoder().decode(JSONValue.self, from: data)
  }

  /// Records the step after a key, replacing the record there. A pruner may remove the
  /// folder, emptied, as it's made: then it's made again, so the record isn't lost.
  package func recordStep(_ build: JSONValue, stage: String?, before: String, _ record: JSONValue) {
    let file = stepFile(build, stage: stage, before: before)
    let folder = file.deletingLastPathComponent()
    let data = Data(record.jsonText.utf8)
    for _ in 0..<3 {
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let temporary = folder.appending(path: ".\(UUID().uuidString)")
      guard (try? data.write(to: temporary)) != nil else { continue }
      if rename(temporary.path(percentEncoded: false), file.path(percentEncoded: false)) == 0 {
        return
      }
      try? FileManager.default.removeItem(at: temporary)
    }
  }

  /// Marks the record of the step after a key as reached now, without writing it again.
  package func touchStep(_ build: JSONValue, stage: String?, before: String) {
    _ = utimes(stepFile(build, stage: stage, before: before).path(percentEncoded: false), nil)
  }

  private func stepFolder(_ build: JSONValue) -> URL {
    root.appending(path: "steps/\(Self.digest(build))", directoryHint: .isDirectory)
  }

  private func stepFile(_ build: JSONValue, stage: String?, before: String) -> URL {
    let name: JSONValue = [
      "stage": stage.map(JSONValue.string) ?? .null, "before": .string(before),
    ]
    return stepFolder(build).appending(path: "\(Self.digest(name)).json")
  }

  private static func digest(_ value: JSONValue) -> String {
    SHA256.hash(data: Data(value.jsonText.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  /// Removes what's recorded of earlier builds that no build has reached for longer than
  /// `maxAge`: run keys, and records of the step after a key, an emptied folder with them.
  func pruneRecords(olderThan maxAge: TimeInterval, now: Date) {
    let manager = FileManager.default
    func modified(_ url: URL) -> Date {
      (try? manager.attributesOfItem(atPath: url.path(percentEncoded: false)))?[
        .modificationDate] as? Date ?? now
    }
    func contents(_ url: URL) -> [URL] {
      ((try? manager.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? []).map {
        url.appending(path: $0)
      }
    }
    for file in contents(root.appending(path: "runs", directoryHint: .isDirectory))
    where now.timeIntervalSince(modified(file)) > maxAge {
      try? manager.removeItem(at: file)
    }
    for folder in contents(root.appending(path: "steps", directoryHint: .isDirectory)) {
      for file in contents(folder) where now.timeIntervalSince(modified(file)) > maxAge {
        try? manager.removeItem(at: file)
      }
      // Only while empty: a record being written in it keeps it.
      _ = rmdir(folder.path(percentEncoded: false))
    }
  }
}
