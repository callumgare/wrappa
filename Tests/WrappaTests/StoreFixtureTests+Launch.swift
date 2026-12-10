import Foundation
import Testing
import WrappaTestSupport

/// A store case that opens its app (`"launch": true` in `case.json`): the app made as a
/// `launch/` case's is, from a Wrappfile or a hand-written `launch.json`, with
/// `before.json` and its hold-locks in place, then its launcher run headless, and checked
/// against `result.json` (as `launch/`'s) and `stores.json`
/// (Tests/Fixtures/stores/README.md, under "Opening the app").
extension StoreFixtureTests {
  /// Whether the case opens its app.
  static func opensApp(_ fixture: FixtureCase) throws -> Bool {
    let info = try WrappaTestSupport.JSONValue(data: Data(contentsOf: fixture.file("case.json")))
    return info["launch"] == .bool(true)
  }

  func storeLaunch(_ original: FixtureCase) async throws {
    let launch = try LaunchFixtureRun(original, realPath: false)
    defer { launch.cleanUp() }
    let run = try StoreFixtureRun(
      fixture: launch.fixture, work: launch.work, tag: "\(original.name)-\(launch.runID)")
    try run.makeBefore()
    let holders = try run.startHolders()
    defer {
      for holder in holders { holder.stop() }
    }
    guard let app = try await launch.makeApp() else { return }
    try launch.prepare()
    let releases = try run.logReleases()
    let logs = launch.logFolder(app)
    let watcher = Task.detached { await Self.release(releases, onceNamedIn: logs) }
    let result = try await launch.launch(app)
    watcher.cancel()
    try launch.check(result, app: app)
    try run.checkStores()
  }

  /// Makes each hold-lock's release file once one of the launcher's own log lines
  /// (`[wrappa] …`) names its holder's app, so a case about waiting for a lock sees the
  /// wait whatever the load, with no fixed sleep.
  static func release(_ releases: [LogRelease], onceNamedIn folder: URL) async {
    var pending = releases
    while !pending.isEmpty, !Task.isCancelled {
      let lines = launcherLines(in: folder)
      pending.removeAll { release in
        guard lines.contains(where: { $0.contains(release.app) }) else { return false }
        FileManager.default.createFile(
          atPath: release.file.path(percentEncoded: false), contents: nil)
        return true
      }
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  /// The launcher's own lines in every log in the folder.
  static func launcherLines(in folder: URL) -> [String] {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
      ?? []
    return names.filter { $0.hasSuffix(".log") }.flatMap { name in
      String(
        decoding: (try? Data(contentsOf: folder.appending(path: name))) ?? Data(), as: UTF8.self
      )
      .split(separator: "\n").map(String.init).filter { $0.hasPrefix("[wrappa] ") }
    }
  }
}

/// A hold-lock let go once the launch's log names its holder: its release file, and the
/// app it holds the lock as.
struct LogRelease: Sendable {
  var file: URL
  var app: String
}

extension StoreFixtureRun {
  /// The release file of the hold-lock at this index of `before.json`'s `hold-locks`, held
  /// `until` `log-names-holder`.
  func logReleaseFile(_ index: Int) -> URL {
    work.appending(path: "release-\(index)-on-log")
  }

  /// The hold-locks held `until` `log-names-holder`.
  func logReleases() throws -> [LogRelease] {
    guard case .array(let holds)? = try expected("before.json")?["hold-locks"] else { return [] }
    return holds.enumerated().compactMap { index, hold in
      guard hold["until"] == .string("log-names-holder"), case .string(let app)? = hold["app"]
      else { return nil }
      return LogRelease(file: logReleaseFile(index), app: app)
    }
  }
}
