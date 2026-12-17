import Foundation
import Testing
import WrappaTestSupport

extension LaunchFixtureRun {
  /// The run against `result.json`, and `after`.
  func check(_ result: LaunchResult, app: URL) throws {
    let folder = logFolder(app)
    let log = newestLog(in: folder)
    var placeholders = placeholders
    placeholders["$LOG"] = log?.path(percentEncoded: false) ?? "(no log)"
    placeholders["$APP"] = app.path(percentEncoded: false).trimmingSuffixSlash
    placeholders["$APP_ID"] = bundleID(app)
    let logLines =
      log.map {
        String(decoding: (try? Data(contentsOf: $0)) ?? Data(), as: UTF8.self)
          .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
          .filter { !$0.isEmpty }
      } ?? []
    let context =
      "\nexit: \(result.exitStatus)\nui:\n\(result.ui.map { "\($0)" }.joined(separator: "\n"))"
      + "\nlog:\n\(logLines.joined(separator: "\n"))\nstderr: \(result.errorOutput)"
    if FileManager.default.fileExists(
      atPath: fixture.file("result.json").path(percentEncoded: false))
    {
      let expected = try WrappaTestSupport.JSONValue(
        data: Data(contentsOf: fixture.file("result.json"))
      ).replacing(placeholders)
      try compare(expected, result: result, logLines: logLines, context: context)
    }
    let ended = checkAfter()
    checkRealHome(bundleID(app))
    checkHandlersAndDownloads(
      expectedFiles: try? fixture.expectedJSON("result.json"), ended: ended)
  }

  /// For a case with handlers, no process is left from the case's folder or its app (any
  /// found is killed); the server got the requests `requests.json` lists; and a download the
  /// case expects in its own download cache (`$WORK/shared-downloads/<hex>`) never
  /// reached the Mac's real one.
  /// `ended`, the processes `after` killed, aren't leftovers: a `SIGKILL` isn't waited for.
  func checkHandlersAndDownloads(
    expectedFiles: WrappaTestSupport.JSONValue?, ended: Set<pid_t> = []
  ) {
    // Only a case with handlers: another may leave what its own `after` checks and the
    // runner ends (a helper holding a lock).
    let registers =
      (try? fixture.text("app.wap"))?.lowercased().contains("register ") ?? false
    if info["rules-script"] != nil || registers {
      let left = leftovers(of: work).filter { !ended.contains($0) }
      killLeftovers(of: work)
      #expect(left.isEmpty, "processes left running from \(work.path): \(left)")
    }
    if let server,
      let expected = try? fixture.expectedJSON("requests.json").replacing(placeholders)
    {
      let made = WrappaTestSupport.JSONValue.array(
        server.requests.map(\.json))
      let difference = JSONSubset.difference(expected: expected, actual: made)
      #expect(difference == nil, "requests: \(difference.map { "\($0)" } ?? "")\nmade: \(made)")
    }
    guard case .object(let files)? = expectedFiles?["files"] else { return }
    // result.json's placeholders are replaced already, in the case's copy.
    let ours =
      work.appending(path: "shared-downloads").path(percentEncoded: false)
      .trimmingSuffixSlash + "/"
    for name in files.keys where name.hasPrefix(ours) {
      let hex = String(name.dropFirst(ours.count))
      #expect(
        !FileManager.default.fileExists(atPath: "/Library/Caches/wrappa/downloads/\(hex)"),
        "the launch put \(hex) in the Mac's real download cache")
    }
  }

  func compare(
    _ expected: WrappaTestSupport.JSONValue, result: LaunchResult, logLines: [String],
    context: String
  ) throws {
    if let status = expected["exit-status"] {
      #expect(status == result.exitStatus, "the exit status\(context)")
    }
    if let ui = expected["ui"] {
      let difference = JSONSubset.eventsDifference(expected: ui, events: result.ui)
      #expect(difference == nil, "ui: \(difference.map { "\($0)" } ?? "")\(context)")
    }
    if let log = expected["log"] {
      let difference = JSONSubset.eventsDifference(
        expected: log, events: logLines.map { .string($0) })
      #expect(difference == nil, "log: \(difference.map { "\($0)" } ?? "")\(context)")
    }
    if case .object(let files)? = expected["files"] {
      let actual = WrappaTestSupport.JSONValue.object(describeFiles(Array(files.keys)))
      let difference = JSONSubset.difference(expected: .object(files), actual: actual)
      #expect(
        difference == nil,
        "files: \(difference.map { "\($0)" } ?? "")\nfound: \(actual)\(context)")
    }
  }

  /// Each path as `files` describes it: `type`, a file's `contents`, a folder's sorted
  /// `entries`, a link's `link`. A path that isn't there has no key.
  func describeFiles(_ paths: [String]) -> [String: WrappaTestSupport.JSONValue] {
    let manager = FileManager.default
    var found: [String: WrappaTestSupport.JSONValue] = [:]
    for path in paths {
      if let target = try? manager.destinationOfSymbolicLink(atPath: path) {
        found[path] = .object(["type": .string("link"), "link": .string(target)])
        continue
      }
      var isFolder: ObjCBool = false
      guard manager.fileExists(atPath: path, isDirectory: &isFolder) else { continue }
      if isFolder.boolValue {
        let names = ((try? manager.contentsOfDirectory(atPath: path)) ?? []).sorted()
        found[path] = .object([
          "type": .string("folder"), "entries": .array(names.map { .string($0) }),
        ])
      } else {
        let text = String(decoding: manager.contents(atPath: path) ?? Data(), as: UTF8.self)
        found[path] = .object(["type": .string("file"), "contents": .string(text)])
      }
    }
    return found
  }

  /// The launch's log: the newest log in the app's log folder that `prepare` didn't put
  /// there.
  func newestLog(in folder: URL) -> URL? {
    var planted: Set<String> = []
    if case .object(let writes)? = info["prepare"]?["write"] {
      planted = Set(writes.keys.map { place($0).lastPathComponent })
    }
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
      ?? []
    let newest = names.filter { $0.hasSuffix(".log") && !planted.contains($0) }.max {
      first, second in
      let a =
        (try? FileManager.default.attributesOfItem(
          atPath: folder.appending(path: first).path(percentEncoded: false))[.modificationDate])
        as? Date
      let b =
        (try? FileManager.default.attributesOfItem(
          atPath: folder.appending(path: second).path(percentEncoded: false))[.modificationDate])
        as? Date
      return (a ?? .distantPast, first) < (b ?? .distantPast, second)
    }
    return newest.map { folder.appending(path: $0) }
  }

  /// `after`'s `running` tags (each must be running: one nothing the launch does may end,
  /// killed once it's checked), `not-running` tags (any found killed) and `absent` paths.
  ///
  /// - Returns: the processes it killed, which may not have ended yet.
  @discardableResult func checkAfter() -> Set<pid_t> {
    var killed: Set<pid_t> = []
    let after = info["after"]
    if case .array(let tags)? = after?["running"] {
      for case .string(let tag) in tags {
        let pids = killTagged(tag)
        killed.formUnion(pids)
        #expect(!pids.isEmpty, "no process tagged \(tag) is running: it was ended")
      }
    }
    if case .array(let tags)? = after?["not-running"] {
      for case .string(let tag) in tags {
        let pids = killTagged(tag)
        killed.formUnion(pids)
        #expect(pids.isEmpty, "a process tagged \(tag) was still running: \(pids)")
      }
    }
    if case .array(let absent)? = after?["absent"] {
      for case .string(let path) in absent {
        #expect(!FileManager.default.fileExists(atPath: path), "\(path) is there")
      }
    }
    return killed
  }

  /// Nothing reached the real home: the launcher took `HOME` from its environment.
  func checkRealHome(_ id: String) {
    guard !id.isEmpty, let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else {
      return
    }
    let real = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    // The Wine session's folder is the app's own in wrappa's caches, so it's never there
    // before a fixture's run.
    for path in [
      "Library/Logs/wrappa/\(id)", "Library/Application Support/\(id)",
      "Library/Caches/wrappa/wine/\(id)",
    ] {
      let url = real.appending(path: path)
      #expect(
        !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)),
        "the launch wrote to the real home: \(url.path(percentEncoded: false))")
    }
  }
}
