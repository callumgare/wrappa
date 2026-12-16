import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// A fixture case made ready to run, for cases that download or unpack
/// (Tests/Fixtures/README.md):
///
/// - a case with a `make-archives.sh` or a `server` is copied to a folder of its own, and
///   its script run there (`/bin/sh`, `PATH=/usr/bin:/bin:/usr/sbin`) before planning;
/// - a case with a `server` gets a `FixtureHTTPServer` serving the copy, its origin put
///   wherever `$SERVER` is written (the `.wap` file, `case.json`, the expected files), and
///   its `server.routes` scripted.
///
/// - a case that writes `$HELPER` (in its `.wap` file or `case.json`) is copied too, the
///   path of `wrappa-test-helper`, as `swift test` built it, put in its place, and `$RUN`
///   replaced by an id of this run's, so the helper's tags (`--tag=<name>-$RUN`) are this
///   run's alone: another checkout testing at the same time never kills them;
/// - a case that writes `$HANDLER` (in a `.wap` file, a `.wap` or `case.json`), or
///   whose `case.json` has `replay` or `rules`, is copied too, `$HANDLER` replaced by the
///   path of `wrappa-test-handler` (Tests/Fixtures/README.md, under "Handlers in a
///   `.wap` file"); the runner places the replays and rules in the copy.
///
/// Any other case is used where it is.
final class PreparedFixture: @unchecked Sendable {
  let fixture: FixtureCase
  let server: FixtureHTTPServer?
  /// The case's copy, removed by `cleanUp()`.
  let copy: URL?
  /// The case's `case.json`, `$SERVER` replaced.
  let info: WrappaTestSupport.JSONValue
  /// `outside`'s processes, started before the case runs, killed by `cleanUp()`.
  private(set) var outside: [Process] = []

  private init(
    fixture: FixtureCase, server: FixtureHTTPServer?, copy: URL?,
    info: WrappaTestSupport.JSONValue
  ) {
    self.fixture = fixture
    self.server = server
    self.copy = copy
    self.info = info
  }

  /// Why a case can't be made on this Mac, so it's skipped rather than failed.
  struct Unavailable: Error, CustomStringConvertible {
    var description: String
  }

  /// `copying` copies any case, as the `handlers/` cases always run in a copy.
  static func prepare(_ original: FixtureCase, copying: Bool = false) async throws
    -> PreparedFixture
  {
    let manager = FileManager.default
    let info = try WrappaTestSupport.JSONValue(
      data: Data(contentsOf: original.file("case.json")))
    let script = original.file("make-archives.sh")
    let hasScript = manager.fileExists(atPath: script.path(percentEncoded: false))
    let wantsServer = info["server"] != nil
    // Builds in sequence change the case's files between builds, so run in a copy.
    // So does a case whose handlers are placed in its copy.
    let wantsCopy =
      info["builds"] != nil || copying || info["replay"] != nil || info["rules"] != nil
      || info["rules-script"] != nil
    let texts = try textFiles(in: original.folder).compactMap {
      try? String(contentsOf: original.folder.appending(path: $0), encoding: .utf8)
    }
    let wantsHelper = texts.contains {
      $0.contains("$HELPER") || $0.contains("$RUN") || $0.contains("$HANDLER")
    }
    guard hasScript || wantsServer || wantsHelper || wantsCopy else {
      return PreparedFixture(fixture: original, server: nil, copy: nil, info: info)
    }
    let work = try temporaryFolder("case")
    let copy = work.appending(path: original.name, directoryHint: .isDirectory)
    try manager.copyItem(at: original.folder, to: copy)
    var server: FixtureHTTPServer?
    do {
      if hasScript {
        // Disk images are made with hdiutil, which can hang where the disk image service
        // is stuck, so the script has a deadline.
        let made = try runWithDeadline(
          "/bin/sh", ["make-archives.sh"], in: copy, seconds: 120,
          environment: [
            "PATH": "/usr/bin:/bin:/usr/sbin", "HOME": work.path(percentEncoded: false),
          ])
        guard made.status == 0 else {
          throw Unavailable(
            description:
              "\(original.name)'s make-archives.sh \(made.timedOut ? "didn't finish in 120 s" : "failed (\(made.status))"): \(made.errorOutput)"
          )
        }
      }
      if wantsHelper {
        let helper = try builtProductsFolder().appending(path: "wrappa-test-helper")
        let handler = try builtProductsFolder().appending(path: "wrappa-test-handler")
        let run = String(UUID().uuidString.prefix(8)).lowercased()
        for name in try filesToReplace(in: copy) {
          let file = copy.appending(path: name)
          let text = try String(contentsOf: file, encoding: .utf8)
          try text.replacingOccurrences(of: "$HELPER", with: helper.path(percentEncoded: false))
            .replacingOccurrences(of: "$HANDLER", with: handler.path(percentEncoded: false))
            .replacingOccurrences(of: "$RUN", with: run)
            .write(to: file, atomically: true, encoding: .utf8)
        }
      }
      let outside = try await startOutside(in: copy)
      if wantsServer {
        let started = try await FixtureHTTPServer(serving: copy)
        server = started
        for name in try filesToReplace(in: copy) {
          let file = copy.appending(path: name)
          let text = try String(contentsOf: file, encoding: .utf8)
          try text.replacingOccurrences(of: "$SERVER", with: started.origin)
            .replacingOccurrences(of: "$LOCALHOST_SERVER", with: started.localhostOrigin)
            .write(to: file, atomically: true, encoding: .utf8)
        }
      }
      let prepared = PreparedFixture(
        fixture: try FixtureCase(area: original.area, folder: copy), server: server, copy: work,
        info: try WrappaTestSupport.JSONValue(
          data: Data(contentsOf: copy.appending(path: "case.json"))))
      prepared.outside = outside
      if let server, case .object(let routes)? = prepared.info["server"]?["routes"] {
        server.setRoutes(
          routes.mapValues { list in
            guard case .array(let responses) = list else { return [] }
            return responses.map(FixtureHTTPServer.Response.init(json:))
          })
      }
      return prepared
    } catch {
      server?.stop()
      FixtureTree.remove(work)
      throw error
    }
  }

  /// The case's text files a `$SERVER` or `$HELPER` may be written in.
  private static func filesToReplace(in folder: URL) throws -> [String] {
    try textFiles(in: folder)
  }

  /// The case's text files a placeholder may be written in: its JSON files (but a
  /// server's) and every `.wap` file: `app.wap`, those a sequence copies over it, its
  /// modules and fmt's files.
  private static func textFiles(in folder: URL) throws -> [String] {
    var names: [String] = []
    let enumerator = FileManager.default.enumerator(atPath: folder.path(percentEncoded: false))
    while let name = enumerator?.nextObject() as? String {
      if name.hasSuffix(".json") && !name.hasPrefix("server/") { names.append(name) }
      if name.hasSuffix(".wap") { names.append(name) }
    }
    return names.filter {
      FileManager.default.fileExists(atPath: folder.appending(path: $0).path(percentEncoded: false))
    }
  }

  /// `case.json`'s `outside`, `{"<NAME>": "<tag>"}`: each the test helper, started by the
  /// test (`--tag=<tag> sleep 300`) outside anything wrappa starts, before the case runs,
  /// its pid put wherever `$<NAME>` is written, so a handler can name a process that isn't
  /// its own (Tests/Fixtures/README.md, under "Processes").
  private static func startOutside(in copy: URL) async throws -> [Process] {
    let info = try WrappaTestSupport.JSONValue(
      data: Data(contentsOf: copy.appending(path: "case.json")))
    guard case .object(let names)? = info["outside"] else { return [] }
    var started: [Process] = []
    for case (let name, .string(let tag)) in names {
      // Outside the case's copy, which no process may be left running from.
      let ready = try temporaryFolder("outside").appending(path: "\(name).ready")
      let process = Process()
      process.executableURL = try builtProductsFolder().appending(path: "wrappa-test-helper")
      process.arguments = [
        "--tag=\(tag)", "--ready=\(ready.path(percentEncoded: false))", "sleep", "300",
      ]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
      started.append(process)
      // A minute: a full run starts many new programs at once, each slow to start.
      let deadline = Date().addingTimeInterval(60)
      var pid: String?
      while pid == nil && Date() < deadline {
        let text = (try? String(contentsOf: ready, encoding: .utf8)) ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
          try await Task.sleep(for: .milliseconds(20))
        } else {
          pid = trimmed
        }
      }
      guard let pid else {
        for process in started { process.terminate() }
        throw Unavailable(description: "the outside process \(tag) didn't start")
      }
      for file in try filesToReplace(in: copy) {
        let url = copy.appending(path: file)
        let text = try String(contentsOf: url, encoding: .utf8)
        try text.replacingOccurrences(of: "$\(name)", with: pid)
          .write(to: url, atomically: true, encoding: .utf8)
      }
    }
    return started
  }

  func cleanUp() {
    for process in outside where process.isRunning {
      process.terminate()
      // Not `waitUntilExit()`: a case may hand wrappa this pid as its own program's, and
      // wrappa, in this process, the helper's parent, then reaps it, so Foundation never
      // hears of its exit and the wait never ends. Its end is looked for instead, a while.
      let pid = process.processIdentifier
      let deadline = Date().addingTimeInterval(10)
      var status: Int32 = 0
      while process.isRunning, Date() < deadline, waitpid(pid, &status, WNOHANG) == 0 {
        usleep(10_000)
      }
    }
    server?.stop()
    if let copy { FixtureTree.remove(copy) }
  }

  /// The caller's download providers `download-providers` gives: a checksum's hex to a
  /// file of the case's.
  var downloadProviders: [any DownloadProvider] {
    guard case .object(let map)? = info["download-providers"] else { return [] }
    var files: [String: URL] = [:]
    for case (let hex, .string(let path)) in map { files[hex] = fixture.file(path) }
    return [MapProvider(files: files)]
  }

  /// Puts `download-cache`'s files in the isolated caches' download cache, under their
  /// hashes, as earlier builds would have.
  func seedDownloadCache(caches: URL) throws {
    guard case .object(let map)? = info["download-cache"] else { return }
    let folder = caches.appending(path: "downloads", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for case (let hex, .string(let path)) in map {
      try FileManager.default.copyItem(at: fixture.file(path), to: folder.appending(path: hex))
    }
  }

  /// What the case says must hold after it ran, built or not: `requests.json`, the
  /// download cache as `download-cache.json` says, and `after`'s `absent` paths,
  /// `no-image-attached` and `not-running` tags (each `--tag=<tag>` of the test helper's,
  /// any found killed, so no test leaves a process behind).
  func checkAfter(caches: URL, placeholders: [String: String] = [:]) throws {
    let manager = FileManager.default
    let info = self.info.replacing(placeholders)
    if let server,
      manager.fileExists(atPath: fixture.file("requests.json").path(percentEncoded: false))
    {
      let actual = WrappaTestSupport.JSONValue.array(
        server.requests.map(\.json))
      let difference = JSONSubset.difference(
        expected: try fixture.expectedJSON("requests.json"), actual: actual)
      #expect(difference == nil, "requests: \(difference.map { "\($0)" } ?? "")\nmade: \(actual)")
    }
    if manager.fileExists(atPath: fixture.file("download-cache.json").path(percentEncoded: false)) {
      let folder = caches.appending(path: "downloads").path(percentEncoded: false)
      let names = ((try? manager.contentsOfDirectory(atPath: folder)) ?? []).filter {
        !$0.hasPrefix(".")
      }
      let actual = WrappaTestSupport.JSONValue.object(
        Dictionary(uniqueKeysWithValues: names.map { ($0, .object([:])) }))
      let difference = JSONSubset.difference(
        expected: try fixture.expectedJSON("download-cache.json"), actual: actual)
      #expect(
        difference == nil, "download cache: \(difference.map { "\($0)" } ?? "")\nholds: \(names)")
    }
    if case .array(let absent)? = info["after"]?["absent"] {
      for case .string(let path) in absent {
        #expect(!manager.fileExists(atPath: path), "\(path) is there")
      }
    }
    // `after`'s `running`: tags a process must still be running with (one the case started
    // outside wrappa, which nothing wrappa does may end).
    if case .array(let tags)? = info["after"]?["running"] {
      for case .string(let tag) in tags {
        let found = try runProgram("/usr/bin/pgrep", ["-f", "--", "--tag=\(tag)"])
        #expect(!found.output.isEmpty, "no process tagged \(tag) is running: it was ended")
      }
    }
    if case .array(let tags)? = info["after"]?["not-running"] {
      for case .string(let tag) in tags {
        let pids = try killTagged(tag)
        #expect(pids.isEmpty, "a process tagged \(tag) was still running: \(pids)")
      }
    }
    if case .string(let image)? = info["after"]?["no-image-attached"] {
      let path = fixture.file(image).path(percentEncoded: false)
      let attached = try runWithDeadline("/usr/bin/hdiutil", ["info"], in: nil, seconds: 60)
      #expect(!attached.output.contains(path), "\(image) is still attached")
    }
  }
}

/// A download provider giving files by their checksums' hex.
struct MapProvider: DownloadProvider {
  var files: [String: URL]

  func file(for checksum: Checksum) async throws -> URL? { files[checksum.sha256] }
}

/// A program run to its end or its deadline.
struct DeadlineResult {
  var status: Int32
  var output: String
  var errorOutput: String
  var timedOut: Bool
}

/// Runs a program, killing it at a deadline.
func runWithDeadline(
  _ executable: String, _ arguments: [String], in folder: URL?, seconds: Double,
  environment: [String: String]? = nil
) throws -> DeadlineResult {
  let logs = try temporaryFolder("run")
  defer { try? FileManager.default.removeItem(at: logs) }
  let out = logs.appending(path: "out")
  let err = logs.appending(path: "err")
  FileManager.default.createFile(atPath: out.path(percentEncoded: false), contents: nil)
  FileManager.default.createFile(atPath: err.path(percentEncoded: false), contents: nil)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  if let folder { process.currentDirectoryURL = folder }
  if let environment { process.environment = environment }
  process.standardOutput = try FileHandle(forWritingTo: out)
  process.standardError = try FileHandle(forWritingTo: err)
  process.standardInput = FileHandle.nullDevice
  try process.run()
  let deadline = Date().addingTimeInterval(seconds)
  var timedOut = false
  while process.isRunning {
    if Date() > deadline {
      timedOut = true
      process.terminate()
      usleep(500_000)
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
      break
    }
    usleep(20_000)
  }
  let status = waitForExit(process, timeout: .seconds(10))
  if status == nil { kill(process.processIdentifier, SIGKILL) }
  return DeadlineResult(
    status: status ?? -1,
    output: String(decoding: (try? Data(contentsOf: out)) ?? Data(), as: UTF8.self),
    errorOutput: String(decoding: (try? Data(contentsOf: err)) ?? Data(), as: UTF8.self),
    timedOut: timedOut)
}

/// Prepares a case, or skips it, saying why, when this Mac can't make what it needs.
func prepared(_ fixture: FixtureCase, copying: Bool = false) async throws -> PreparedFixture {
  if fixture.name == "unpack-dmg" {
    // Making the image and attaching it stall the whole Mac's disk image service where
    // it's stuck, as it was on the Mac this was written on (macOS 27.2), so the case is
    // for checking by hand, not run here: Tests/Fixtures/build/unpack-dmg.
    try Test.cancel(
      "skipped: disk images can't be attached reliably on this Mac (diskarbitration stalls); test it by hand"
    )
  }
  do {
    return try await PreparedFixture.prepare(fixture, copying: copying)
  } catch let unavailable as PreparedFixture.Unavailable where fixture.name == "unpack-dmg" {
    // hdiutil can't make or attach images on a Mac whose disk image service is stuck
    // (seen on macOS 27.2: "Resource temporarily unavailable"), which isn't wrappa's to fix.
    try Test.cancel("skipped: \(unavailable)")
  }
}
