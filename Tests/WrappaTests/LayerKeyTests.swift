import Darwin
import Foundation
import Synchronization
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// A project folder, the Wrappfile and what it reads, built against one cache in a folder
/// of the test's, with roots of its own.
private struct Bench {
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

  /// A request for the project's Wrappfile, the project folder allowed.
  func request(target: String? = nil, allowing: Bool = true) -> BuildRequest {
    var request = BuildRequest(wrappfile: project.appending(path: "Wrappfile"))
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
    for event in events.withLock({ $0 }) where event.kind == .stepFinished {
      guard let line = event.fields["step"]?["at"]?["line"]?.numberValue,
        let outcome = event.fields["outcome"]?.stringValue
      else { continue }
      outcomes[Int(line)] = outcome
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
private func setModified(_ url: URL, to date: Date) throws {
  try FileManager.default.setAttributes(
    [.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
}

private func modified(_ url: URL) throws -> Date {
  try #require(
    try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[
      .modificationDate] as? Date)
}

/// What goes into a step's layer key, and when a build restores it.
@Suite struct LayerKeyTests {
  /// A step that reads a session store another stage's step wrote is keyed on a hash of
  /// what it holds, so it's restored while that's the same, though the store is new.
  /// @see docs/building/layers.md § "What a source adds to a key" - a session store an
  /// earlier step of the build wrote is in the key as a hash of what it holds
  @Test func aSessionStoresReaderIsRestoredWhileItHoldsTheSame() async throws {
    let bench = try Bench("session-reader")
    defer { bench.remove() }
    try bench.write(
      """
      STORE work --retention=session
      APP --default-id=com.example.session
      STAGE writer
        RUN mkdir Resources && echo w > Resources/w.txt
        RUN --mount=type=store,source=work,target=w echo hi > w/x
      END
      STAGE reader
        RUN mkdir Resources
        RUN --mount=type=store,source=work,target=w,snapshot=true cp w/x Resources/x
      END
      STAGE game
        ADD stage://writer/Resources/w.txt Resources/w.txt
        ADD stage://reader/Resources/x Resources/x
        LAUNCH /usr/bin/true
      END
      """, to: "Wrappfile")
    let request = bench.request(target: "game", allowing: false)
    _ = try await bench.build(request, 1)
    let second = try await bench.build(request, 2)
    #expect(second.outcomes[4] == "restored", "\(second.outcomes)")
    #expect(second.outcomes[5] == "ran", "the writer was restored: \(second.outcomes)")
    #expect(
      second.outcomes[9] == "restored",
      "the reader ran: \(second.outcomes)\n\(second.log.map(\.message).joined(separator: "\n"))")
    #expect(bench.built(2, "Resources/x") == "hi\n")
  }

  /// A file's mode changed inside an added folder, or its contents replaced with its size
  /// and modification time kept, changes the key: the hash cache sees both.
  /// @see docs/building/layers.md § "What a source adds to a key" - a hash is worked out
  /// once while its file is unchanged: by its device, inode, size, mode, and modification
  /// and change times
  @Test func anAddedFoldersModesAndContentsAreInTheKey() async throws {
    let bench = try Bench("folder-modes")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.modes
      ADD tools/ Resources/tools/
      RUN ls Resources/tools
      LAUNCH /usr/bin/true
      """, to: "Wrappfile")
    try bench.write("#!/bin/sh\necho one\n", to: "tools/run.sh")
    let script = bench.project.appending(path: "tools/run.sh")
    let request = bench.request()
    let first = try await bench.keys(request)
    #expect(try await bench.keys(request)[2] == first[2], "the key isn't stable")
    chmod(script.path(percentEncoded: false), 0o755)
    let executable = try await bench.keys(request)
    #expect(executable[2] != first[2], "chmod +x left the key as it was")
    // The same size, its modification time put back.
    let time = try modified(script)
    try Data("#!/bin/sh\necho two\n".utf8).write(to: script)
    try setModified(script, to: time)
    let replaced = try await bench.keys(request)
    #expect(replaced[2] != executable[2], "new contents left the key as it was")
    // The hash cache itself: a folder's hash follows a mode changed inside it.
    let hashing = SourceHashing(cache: bench.folder.appending(path: "hashes"))
    let tools = bench.project.appending(path: "tools")
    let hashed = try hashing.hash(tools)
    chmod(script.path(percentEncoded: false), 0o644)
    #expect(try hashing.hash(tools) != hashed)
  }

  /// A single file's mode is in an ADD's key, as ADD keeps it, unless --chmod sets it.
  /// @see docs/building/layers.md § "What a source adds to a key" - what an ADD copies from
  /// the Mac without --chmod has its files' modes in the key too
  @Test func anAddedFilesModeIsInTheKeyUnlessChmodSetsIt() async throws {
    let bench = try Bench("file-mode")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.modes
      ADD run.sh MacOS/run.sh
      ADD --chmod=755 run.sh MacOS/set.sh
      LAUNCH /usr/bin/true
      """, to: "Wrappfile")
    try bench.write("#!/bin/sh\n", to: "run.sh")
    let file = bench.project.appending(path: "run.sh")
    chmod(file.path(percentEncoded: false), 0o644)
    let request = bench.request()
    let before = try await bench.keys(request)
    chmod(file.path(percentEncoded: false), 0o755)
    let after = try await bench.keys(request)
    #expect(after[2] != before[2], "the mode isn't in the ADD's key")
    // The second ADD's parent changed, so compare what its own source adds instead.
    let plan = try await bench.wrappa().plan(request)
    let worker = try bench.wrappa().keyWorker(plan, request: request)
    await worker.workOut()
    let sources = worker.stages[0]?.inputs[1]?["sources"]?.arrayValue ?? []
    #expect(sources.count == 1)
    #expect(sources.first?["modes"] == nil, "--chmod sets the mode, but it's in the key")
  }

  /// A RUN may read anything an allowed path allows, so its key holds their hashes, and
  /// a change there runs it again, though its command names no file; the Wrappfile itself
  /// is left out, so editing it elsewhere keeps the step's layer.
  /// @see docs/building/layers.md § "What a source adds to a key" - every allowed path, for
  /// a RUN or START, whether or not its command names it: its hash, leaving out the
  /// Wrappfiles the plan was read from and the app being built
  @Test func aRunIsKeyedOnWhatTheAllowedPathsHold() async throws {
    let bench = try Bench("allowed-paths")
    defer { bench.remove() }
    let text = """
      APP --default-id=com.example.allowed
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """
    try bench.write(text, to: "Wrappfile")
    try bench.write("one\n", to: "data/notes.txt")
    let request = bench.request()
    _ = try await bench.build(request, 1)
    #expect(try await bench.build(request, 2).outcomes[2] == "restored")
    try bench.write("two\n", to: "data/notes.txt")
    #expect(try await bench.build(request, 3).outcomes[2] == "ran")
    // A comment added to the Wrappfile, which is under the allowed path, keeps it.
    try bench.write("# a comment\n" + text, to: "Wrappfile")
    #expect(try await bench.build(request, 4).outcomes[3] == "restored")
  }

  /// An input's path is in a RUN's key, by its fingerprint, though its command doesn't
  /// name it.
  /// @see docs/building/layers.md § "What a source adds to a key" - every input's path, for
  /// a RUN or START, whether or not its command names it: its fingerprint
  @Test func aRunIsKeyedOnEveryInputsPath() async throws {
    let bench = try Bench("input-paths")
    defer { bench.remove() }
    try bench.write(
      """
      INPUT disc --kind=host-relative-path
      APP --default-id=com.example.inputs
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """, to: "Wrappfile")
    try bench.write("a\n", to: "disc/readme.txt")
    var request = bench.request(allowing: false)
    request.inputs["disc"] = .hostRelativePath(bench.project.appending(path: "disc"))
    let before = try await bench.keys(request)
    try bench.write("ab\n", to: "disc/readme.txt")
    #expect(try await bench.keys(request)[3] != before[3])
  }

  /// A script's interpreter is read from the file an ADD put there only while nothing
  /// since could have changed it: an ADD of a folder over it forgets it.
  /// @see docs/building/layers.md § "A script's interpreter" - the step's source, if an ADD
  /// of a file of the Mac's put the script there and nothing since could have changed it
  @Test func anAddCoveringAScriptForgetsWhereItCameFrom() async throws {
    let bench = try Bench("covered-script")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.covered
      ADD script.sh tools/run.sh
      ADD folder/ tools/
      RUN tools/run.sh
      LAUNCH /usr/bin/true
      """, to: "Wrappfile")
    try bench.write("#!/bin/sh\n", to: "script.sh")
    try bench.write("#!/bin/zsh\n", to: "folder/run.sh")
    chmod(bench.project.appending(path: "script.sh").path(percentEncoded: false), 0o755)
    chmod(bench.project.appending(path: "folder/run.sh").path(percentEncoded: false), 0o755)
    let plan = try await bench.wrappa().plan(bench.request())
    let run = try #require(plan.steps.flatMap(\.executed).first { $0.keyword == "RUN" })
    #expect(
      run.key == nil,
      "the interpreter was read from the file the folder covered: \(String(describing: run.programs))"
    )
    let interpreters = bench.caches.appending(path: "layers-interpreters")
    #expect(!FileManager.default.fileExists(atPath: interpreters.path(percentEncoded: false)))
  }

  /// With the cache off, a build reads and writes nothing of the layer cache, nor what's
  /// beside it, and prunes nothing; a plan writes nothing there either.
  /// @see docs/building/layers.md § "Build layers" - what is cached is a policy: off
  /// restores no layer and keeps none, writes nothing beside them, nor prunes; a plan
  /// writes neither the hash cache nor the interpreter record
  @Test func theCacheOffAndAPlanWriteNothingThere() async throws {
    let bench = try Bench("cache-off")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.off
      ADD tools/ Resources/tools/
      RUN Resources/tools/run.sh
      LAUNCH /usr/bin/true
      """, to: "Wrappfile")
    try bench.write("#!/bin/sh\nmkdir -p Resources\n", to: "tools/run.sh")
    chmod(bench.project.appending(path: "tools/run.sh").path(percentEncoded: false), 0o755)
    var request = bench.request()
    _ = try await bench.wrappa().plan(request)
    request.cache = .off
    _ = try await bench.build(request, 1)
    for left in ["layers", "hashes", "layers-interpreters"] {
      let path = bench.caches.appending(path: left).path(percentEncoded: false)
      let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
      #expect(names.isEmpty, "\(left) holds \(names)")
    }
  }

  /// A miss names an input by its name.
  /// @see docs/building/layers.md § "Build layers" - which inputs differ, each named (a
  /// source by its path, an input by its name)
  @Test func aMissNamesAnInputByItsName() async throws {
    let bench = try Bench("miss-input")
    defer { bench.remove() }
    try bench.write(
      """
      INPUT disc --kind=host-relative-path
      APP --default-id=com.example.miss
      RUN mkdir Resources
      ADD ${input.disc} Resources/disc
      RUN ls Resources/disc > Resources/listing.txt
      LAUNCH /usr/bin/true
      """, to: "Wrappfile")
    try bench.write("a\n", to: "disc/readme.txt")
    var request = bench.request(allowing: false)
    request.inputs["disc"] = .hostRelativePath(bench.project.appending(path: "disc"))
    _ = try await bench.build(request, 1)
    try bench.write("ab\n", to: "disc/readme.txt")
    let second = try await bench.build(request, 2)
    let misses = second.log.filter { $0.category == "layers" && $0.message.contains("no layer") }
    #expect(
      misses.contains { $0.message.contains("the input disc") },
      "\(misses.map(\.message))")
  }
}
