import Foundation
import Synchronization
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// The layer keys a `.wap` file is planned with, by each node's line: "none" for a node
/// without one.
private func keys(_ text: String, in folder: URL) async throws -> [Int: String] {
  try text.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
  var configuration = Configuration(
    caches: .isolated(at: folder.appending(path: "caches")),
    resourceFolder: try builtProductsFolder())
  configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
  configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
  var request = BuildRequest(file: folder.appending(path: "app.wap"))
  request.access.paths.append(folder)
  let plan = try await Wrappa(configuration: configuration).plan(request)
  var found: [Int: String] = [:]
  for step in plan.steps.flatMap(\.executed) { found[step.at.line] = step.key ?? "none" }
  return found
}

/// The layer cache as builds use it: what's in a key, and builds sharing one cache.
@Suite struct LayerBuildTests {
  /// @see docs/building/what-builds-keep.md § "Layers" - each process started and mount in
  /// place beside it, as planned
  @Test func whatsAliveBesideAStepIsInItsKey() async throws {
    let folder = try temporaryFolder("alive-key")
    defer { FixtureTree.remove(folder) }
    try FileManager.default.createDirectory(
      at: folder.appending(path: "assets"), withIntermediateDirectories: true)
    try Data("a\n".utf8).write(to: folder.appending(path: "assets/a.txt"))
    try FileManager.default.createDirectory(
      at: folder.appending(path: "other"), withIntermediateDirectories: true)
    try Data("a\n".utf8).write(to: folder.appending(path: "other/a.txt"))
    // A MOUNT isn't a step, so it has no key of its own: only what's alive beside the RUN
    // after it differs.
    let written = { (source: String) in
      """
      APP --default-id=com.example.alive
      RUN mkdir Resources
      MOUNT bind --source=\(source) --target=assets AS assets
      RUN ls Resources
      UNMOUNT assets
      LAUNCH /usr/bin/true
      """
    }
    let first = try await keys(written("assets"), in: folder)
    let second = try await keys(written("other"), in: folder)
    #expect(first[2] != nil && first[2] != "none")
    #expect(first[2] == second[2])
    #expect(first[3] == "none", "a MOUNT has a key: \(first)")
    #expect(first[4] != nil && first[4] != "none")
    #expect(first[4] != second[4])
  }

  /// @see docs/building/what-builds-keep.md § "Layers" - a layer is put in place whole, under
  /// a lock on its key, so none is ever taken half made
  @Test(.timeLimit(.minutes(2)))
  func buildsSharingACacheAtOnceEachBuild() async throws {
    let folder = try temporaryFolder("shared-cache")
    defer { FixtureTree.remove(folder) }
    let text = """
      APP --default-id=com.example.shared
      RUN mkdir Resources
      RUN echo one > Resources/one.txt
      RUN echo two > Resources/two.txt
      LAUNCH /usr/bin/true
      """
    try text.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let roots = try fixtureRoots(under: folder.appending(path: "roots"))
    @Sendable func build(_ name: String) async throws -> [BuildEvent] {
      var configuration = Configuration(
        caches: .isolated(at: folder.appending(path: "caches")),
        resourceFolder: try builtProductsFolder())
      configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
      configuration.roots = roots
      let wrappa = try Wrappa(configuration: configuration)
      var request = BuildRequest(file: folder.appending(path: "app.wap"))
      request.destination = .init(
        folder.appending(path: "Out/\(name).app", directoryHint: .isDirectory))
      let collected = Mutex<[BuildEvent]>([])
      try await wrappa.build(request) { event in collected.withLock { $0.append(event) } }
      await wrappa.layers.waitForPruning()
      return collected.withLock { $0 }
    }
    async let a = build("A")
    async let b = build("B")
    _ = try await (a, b)
    for name in ["A", "B"] {
      let two = folder.appending(path: "Out/\(name).app/Contents/Resources/two.txt")
      #expect(try String(contentsOf: two, encoding: .utf8) == "two\n")
    }
    // What they kept is whole: the next build restores every step.
    let events = try await build("C")
    let outcomes = stepOutcomes(events).map(\.outcome)
    #expect(outcomes == ["restored", "restored", "restored"])
    let layers = folder.appending(path: "caches/layers").path(percentEncoded: false)
    let names = try FileManager.default.contentsOfDirectory(atPath: layers)
    #expect(!names.contains { $0.hasPrefix(".tmp-") || $0.hasPrefix(".trash-") })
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
