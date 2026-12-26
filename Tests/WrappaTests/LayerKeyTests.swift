import Darwin
import Foundation
import Synchronization
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// What goes into a step's layer key, and when a build restores it.
@Suite struct LayerKeyTests {
  /// A step that reads a session store another stage's step wrote is keyed on a hash of
  /// what it holds, so it's restored while that's the same, though the store is new.
  /// @see docs/building/what-builds-keep.md § "What a source adds to a key" - a session store an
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
      """, to: "app.wap")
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
  /// @see docs/building/what-builds-keep.md § "What a source adds to a key" - a hash is worked out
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
      """, to: "app.wap")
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

  /// A single file's mode is in an ADD's key, as ADD keeps it, unless an octal --chmod sets it.
  /// @see docs/building/what-builds-keep.md § "What a source adds to a key" - what an ADD copies from
  /// the Mac without --chmod has its files' modes in the key too
  @Test func anAddedFilesModeIsInTheKeyUnlessChmodSetsIt() async throws {
    let bench = try Bench("file-mode")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.modes
      ADD run.sh MacOS/run.sh
      ADD --chmod=755 run.sh MacOS/set.sh
      ADD --chmod=u+w run.sh MacOS/changed.sh
      LAUNCH /usr/bin/true
      """, to: "app.wap")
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
    // A symbolic --chmod changes the mode ADD keeps, so it's still in the key.
    let changed = worker.stages[0]?.inputs[2]?["sources"]?.arrayValue ?? []
    #expect(changed.first?["modes"] != nil, "--chmod=u+w changes the mode, which isn't in the key")
  }

  /// A RUN may read anything an allowed path allows, so its key holds their hashes, and
  /// a change there runs it again, though its command names no file; the `.wap` file itself
  /// is left out, so editing it elsewhere keeps the step's layer.
  /// @see docs/building/what-builds-keep.md § "What a source adds to a key" - every allowed path, for
  /// a RUN or START, whether or not its command names it: its hash, leaving out the
  /// `.wap` files the plan was read from and the app being built
  @Test func aRunIsKeyedOnWhatTheAllowedPathsHold() async throws {
    let bench = try Bench("allowed-paths")
    defer { bench.remove() }
    let text = """
      APP --default-id=com.example.allowed
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """
    try bench.write(text, to: "app.wap")
    try bench.write("one\n", to: "data/notes.txt")
    let request = bench.request()
    _ = try await bench.build(request, 1)
    #expect(try await bench.build(request, 2).outcomes[2] == "restored")
    try bench.write("two\n", to: "data/notes.txt")
    #expect(try await bench.build(request, 3).outcomes[2] == "ran")
    // A comment added to the `.wap` file, which is under the allowed path, keeps it.
    try bench.write("# a comment\n" + text, to: "app.wap")
    #expect(try await bench.build(request, 4).outcomes[3] == "restored")
  }

  /// An entry of an allowed folder wrappa can't hash, a FIFO or a file it can't read,
  /// never hides a change to the rest of the folder.
  /// @see docs/building/what-builds-keep.md § "An allowed path's hash" - an entry wrappa can't
  /// read never hides a change to the rest
  @Test func anUnreadableEntryNeverHidesAChangeBesideIt() async throws {
    let bench = try Bench("allowed-unreadable")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.unreadable
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """, to: "app.wap")
    try bench.write("one\n", to: "data/notes.txt")
    let request = bench.request()
    #expect(
      mkfifo(bench.project.appending(path: "data/pipe").path(percentEncoded: false), 0o644) == 0)
    let withFIFO = try await bench.keys(request)
    try bench.write("two\n", to: "data/notes.txt")
    #expect(try await bench.keys(request)[2] != withFIFO[2], "a FIFO hid the change")
    let locked = bench.project.appending(path: "data/locked.txt")
    try Data("secret\n".utf8).write(to: locked)
    chmod(locked.path(percentEncoded: false), 0)
    defer { chmod(locked.path(percentEncoded: false), 0o644) }
    let withLocked = try await bench.keys(request)
    try bench.write("three\n", to: "data/notes.txt")
    #expect(try await bench.keys(request)[2] != withLocked[2], "an unreadable file hid the change")
  }

  /// The apps wrappa built, wherever they're built to, an app being staged and wrappa's
  /// caches are left out of an allowed path's hash, so a plan's keys are the build's, and
  /// building to another `--out` restores.
  /// @see docs/building/what-builds-keep.md § "An allowed path's hash" - every app wrappa built, an
  /// app being staged beside its destination, wrappa's caches; a plan's keys are the
  /// build's
  @Test func whatWrappaMakesIsLeftOutOfAnAllowedPath() async throws {
    let bench = try Bench("allowed-left-out")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.leftout
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """, to: "app.wap")
    try bench.write("one\n", to: "data/notes.txt")
    // The whole bench is allowed: the project, the caches and where the apps are built.
    // The folder the apps go in is there already: one a build makes counts as any folder.
    try FileManager.default.createDirectory(
      at: bench.folder.appending(path: "Out"), withIntermediateDirectories: true)
    var request = bench.request(allowing: false)
    request.access.paths.append(bench.folder)
    let planned = try await bench.keys(request)
    let key = try #require(planned[2])
    _ = try await bench.build(request, 1)
    let layers = LayerStore(root: bench.caches.appending(path: "layers"))
    #expect(layers.has(key), "the build's key isn't the plan's")
    #expect(try await bench.keys(request) == planned, "the app built changed the keys")
    // Another --out, with the first app still there.
    #expect(try await bench.build(request, 2).outcomes[2] == "restored")
    // An app being staged beside its destination.
    let staging = bench.folder.appending(path: "Out/.Built-3.app.wrappa-staging-0123")
    try FileManager.default.createDirectory(
      at: staging.appending(path: "Contents"), withIntermediateDirectories: true)
    try Data("half\n".utf8).write(to: staging.appending(path: "Contents/x"))
    #expect(try await bench.keys(request) == planned, "a staging folder changed the keys")
    // What isn't wrappa's own still counts.
    try bench.write("two\n", to: "data/notes.txt")
    #expect(try await bench.keys(request)[2] != key)
  }

  /// With `--allow-path=*` no allowed path is in a RUN's key.
  /// @see docs/building/what-builds-keep.md § "What a source adds to a key" - not with
  /// --allow-path=*, which allows the whole Mac: then no allowed path is in the key
  @Test func anyPathKeepsAllowedPathsOutOfTheKey() async throws {
    let bench = try Bench("allowed-any")
    defer { bench.remove() }
    try bench.write(
      """
      APP --default-id=com.example.any
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """, to: "app.wap")
    try bench.write("one\n", to: "data/notes.txt")
    var request = bench.request()
    request.access.anyPath = true
    let before = try await bench.keys(request)
    try bench.write("two\n", to: "data/notes.txt")
    #expect(try await bench.keys(request)[2] == before[2])
  }

  /// An input's path inside an allowed folder is left out of the folder's hash: it's in
  /// the key by its fingerprint.
  /// @see docs/building/what-builds-keep.md § "An allowed path's hash" - every input's path, which is
  /// in the key by its fingerprint instead
  @Test func anInputsPathIsLeftOutOfAnAllowedPath() async throws {
    let bench = try Bench("allowed-input")
    defer { bench.remove() }
    try bench.write(
      """
      INPUT disc --kind=host-relative-path
      APP --default-id=com.example.inputs
      RUN mkdir Resources
      LAUNCH /usr/bin/true
      """, to: "app.wap")
    try bench.write("a\n", to: "disc/readme.txt")
    var request = bench.request()
    request.inputs["disc"] = .hostRelativePath(bench.project.appending(path: "disc"))
    func allowed() async throws -> [JSONValue] {
      let wrappa = try bench.wrappa()
      return wrappa.keyWorker(try await wrappa.plan(request), request: request).allowedPaths()
    }
    let before = try await allowed()
    let keys = try await bench.keys(request)
    try bench.write("ab\n", to: "disc/readme.txt")
    #expect(try await allowed() == before, "the input was hashed with the allowed folder")
    #expect(try await bench.keys(request)[3] != keys[3], "the input's fingerprint isn't there")
  }

  /// An input's path is in a RUN's key, by its fingerprint, though its command doesn't
  /// name it.
  /// @see docs/building/what-builds-keep.md § "What a source adds to a key" - every input's path, for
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
      """, to: "app.wap")
    try bench.write("a\n", to: "disc/readme.txt")
    var request = bench.request(allowing: false)
    request.inputs["disc"] = .hostRelativePath(bench.project.appending(path: "disc"))
    let before = try await bench.keys(request)
    try bench.write("ab\n", to: "disc/readme.txt")
    #expect(try await bench.keys(request)[3] != before[3])
  }

  /// A script's interpreter is read from the file an ADD put there only while nothing
  /// since could have changed it: an ADD of a folder over it forgets it.
  /// @see docs/building/what-builds-keep.md § "A script's interpreter" - the step's source, if an ADD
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
      """, to: "app.wap")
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
  /// @see docs/building/what-builds-keep.md § "Layers" - what is cached is a policy: off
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
      """, to: "app.wap")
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
  /// @see docs/building/what-builds-keep.md § "Layers" - which inputs differ, each named (a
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
      """, to: "app.wap")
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

  /// The same project in another folder plans an ADD that unpacks with a program as a
  /// candidate to the same key: the context it would be asked in names its folder as the
  /// `.wap` file's, not where that is on the Mac.
  /// @see docs/building/what-builds-keep.md § "Layers" - an ADD that unpacks holds every
  /// registered unpacker that could unpack each level, a program by the context it's
  /// asked in, its folder from the `.wap` file's
  @Test func anUnpackingAddsKeyIsTheSameForTheProjectElsewhere() async throws {
    var keys: [String] = []
    for name in ["unpack-here", "unpack-there"] {
      let bench = try Bench(name)
      defer { bench.remove() }
      try bench.write(
        """
        REGISTER UNPACKER tools/unpack
        APP --default-id=com.example.elsewhere
        ADD --checksum=sha256:4c13aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --unpack https://example.com/data.cab Resources/data/
        LAUNCH /usr/bin/true
        """, to: "app.wap")
      try bench.write("#!/bin/sh\nexit 1\n", to: "tools/unpack")
      chmod(bench.project.appending(path: "tools/unpack").path(percentEncoded: false), 0o755)
      let found = try await bench.keys(bench.request())
      keys.append(try #require(found[3].flatMap { $0 == "none" ? nil : $0 }))
    }
    #expect(keys[0] == keys[1], "the project's folder is in the key")
  }
}
