import Darwin
import Foundation
import Synchronization
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// A project folder, the `.wap` file and what it reads, built against one cache in a folder
/// of the test's, with roots of its own.
struct Bench {
  let folder: URL
  let project: URL
  let roots: Roots

  init(_ name: String) throws {
    folder = try temporaryFolder(name)
    project = folder.appending(path: "project", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    roots = try fixtureRoots(under: folder.appending(path: "roots"))
  }

  var caches: URL { folder.appending(path: "caches", directoryHint: .isDirectory) }

  func remove() { FixtureTree.remove(folder) }

  /// Writes a file of the project's.
  func write(_ text: String, to path: String) throws {
    let file = project.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  func wrappa(log: (@Sendable (LogEntry) -> Void)? = nil) throws -> Wrappa {
    var configuration = Configuration(
      caches: .isolated(at: caches), resourceFolder: try builtProductsFolder(), log: log)
    configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    configuration.roots = roots
    return try Wrappa(configuration: configuration)
  }

  /// A request for the project's `.wap` file, the project folder allowed.
  func request(target: String? = nil, allowing: Bool = true) -> BuildRequest {
    var request = BuildRequest(file: project.appending(path: "app.wap"))
    request.target = target
    if allowing { request.access.paths.append(project) }
    return request
  }

  /// The layer keys a plan gives each node, by its line: "none" for none.
  func keys(_ request: BuildRequest) async throws -> [Int: String] {
    let plan = try await wrappa().plan(request)
    var found: [Int: String] = [:]
    for step in (plan.steps + plan.buildEnd).flatMap(\.executed) {
      found[step.at.line] = step.key ?? "none"
    }
    return found
  }

  /// Builds into a folder of its own: each step's outcome by its line, and what's logged.
  func build(_ request: BuildRequest, _ number: Int) async throws -> (
    outcomes: [Int: String], log: [LogEntry]
  ) {
    let entries = Mutex<[LogEntry]>([])
    let wrappa = try wrappa(log: { entry in entries.withLock { $0.append(entry) } })
    var request = request
    request.destination = .init(
      folder.appending(path: "Out/Built-\(number).app", directoryHint: .isDirectory))
    let events = Mutex<[BuildEvent]>([])
    try await wrappa.build(request) { event in events.withLock { $0.append(event) } }
    await wrappa.layers.waitForPruning()
    var outcomes: [Int: String] = [:]
    let all = events.withLock { $0 }
    let runs = plannedRuns(all)
    for event in all where event.kind == .statementEnded {
      guard let line = event.run.flatMap({ runs[$0]?.line }),
        let outcome = event.fields["outcome"]?.stringValue
      else { continue }
      outcomes[line] = outcome
    }
    return (outcomes, entries.withLock { $0 })
  }

  /// What the built app holds at a path.
  func built(_ number: Int, _ path: String) -> String? {
    try? String(
      contentsOf: folder.appending(path: "Out/Built-\(number).app/Contents/\(path)"),
      encoding: .utf8)
  }
}

/// Moves a file's modification time to a given one, as a copy that keeps times would.
func setModified(_ url: URL, to date: Date) throws {
  try FileManager.default.setAttributes(
    [.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
}

func modified(_ url: URL) throws -> Date {
  try #require(
    try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[
      .modificationDate] as? Date)
}
