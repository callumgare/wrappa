import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// Events gathered from a sink, as they come.
private final class Gathered: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [BuildEvent] = []

  func append(_ event: BuildEvent) { lock.withLock { events.append(event) } }
  var runs: [Int?] { lock.withLock { events.map(\.run) } }
  var all: [BuildEvent] { lock.withLock { events } }
}

/// A stage built again, its runs reported already as restored, has its events dropped;
/// nothing else's is (docs/formats/events.md § "Runs reached and ended" - a stage a restored
/// layer covers is reported where the run order would have built it).
@Suite struct MutedStageTests {
  /// Runs 1 (a stage) holding 2 and 3, and 4 (another stage) holding 5.
  private func sink() -> (EventSink, Gathered) {
    let gathered = Gathered()
    let sink = EventSink(buildID: "build") { gathered.append($0) }
    sink.know(parents: [2: 1, 3: 1, 5: 4])
    return (sink, gathered)
  }

  @Test func onlyTheMutedBlocksRunsAreDropped() async {
    let (sink, gathered) = sink()
    await sink.muting(1) {
      for run in [1, 2, 3, 4, 5] {
        sink.send(.output, BuildEvent.outputFields(run: run, stream: "stdout", line: "x"))
      }
      // From another task, as a process's exit watcher or the signal bus sends.
      await Task.detached {
        sink.send(.processEnded, ["run": 5, "process": "other", "outcome": "stopped"])
        sink.send(.processEnded, ["run": 3, "process": "muted", "outcome": "stopped"])
      }.value
      sink.send(.warning, BuildEvent.warningFields("about no run", at: nil))
    }
    sink.send(.output, BuildEvent.outputFields(run: 2, stream: "stdout", line: "after"))
    #expect(gathered.runs == [4, 5, 5, nil, 2])
  }

  @Test func anEventAboutNoRunIsDroppedWhereItsKindNeedsOne() {
    let (sink, gathered) = sink()
    sink.send(.output, BuildEvent.outputFields(run: nil, stream: "stdout", line: "x"))
    sink.send(.warning, ["message": "a warning", "run": .null])
    sink.send(.signalTriggered, ["run": .null, "signal": "s", "data": [:], "by": [:]])
    #expect(gathered.all.map(\.kind) == [.warning, .signalTriggered])
    #expect(gathered.all.first?.fields["run"] == nil)
  }
}

/// A layer restored beside a stage's tree and swapped in, so a restore that fails leaves
/// the tree as it was for the steps that then run.
@Suite struct RestoreSwapTests {
  private func store() throws -> (LayerStore, URL) {
    let folder = try temporaryFolder("swap")
    return (LayerStore(root: folder.appending(path: "layers", directoryHint: .isDirectory)), folder)
  }

  private func tree(at app: URL, holding text: String) throws {
    let file = app.appending(path: "Contents/Resources/file.txt")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
  }

  private func text(in app: URL) throws -> String {
    try String(contentsOf: app.appending(path: "Contents/Resources/file.txt"), encoding: .utf8)
  }

  @Test func aLayerReplacesTheTreeThere() throws {
    let (store, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let kept = folder.appending(path: "kept/A.app", directoryHint: .isDirectory)
    try tree(at: kept, holding: "layer")
    try store.keep(kept, key: "key", record: [:])
    let app = folder.appending(path: "stage/A.app", directoryHint: .isDirectory)
    try tree(at: app, holding: "before")
    _ = try Builder.swapIn("key", from: store, at: app)
    #expect(try text(in: app) == "layer")
    let left = try FileManager.default.contentsOfDirectory(
      atPath: app.deletingLastPathComponent().path(percentEncoded: false))
    #expect(left == ["A.app"], "nothing set aside is left: \(left)")
  }

  @Test func aRestoreThatFailsLeavesTheTreeAsItWas() throws {
    let (store, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let kept = folder.appending(path: "kept/A.app", directoryHint: .isDirectory)
    try tree(at: kept, holding: "layer")
    try store.keep(kept, key: "key", record: [:])
    try FileManager.default.removeItem(at: store.folder("key").appending(path: "tree"))
    let app = folder.appending(path: "stage/A.app", directoryHint: .isDirectory)
    try tree(at: app, holding: "before")
    #expect(throws: (any Error).self) { try Builder.swapIn("key", from: store, at: app) }
    #expect(try text(in: app) == "before")
    let left = try FileManager.default.contentsOfDirectory(
      atPath: app.deletingLastPathComponent().path(percentEncoded: false))
    #expect(left == ["A.app"], "nothing set aside is left: \(left)")
  }
}
