import Foundation
import Testing
import WrappaExecutor
import WrappaPlanner
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// What a mount type's place step may ask wrappa to set aside at build: a path in the
/// tree that its writes name, which names a file or folder.
/// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
@Suite struct BuildSetAsideTests {
  /// A tree holding `Resources/saves`, the path a type's writes name.
  private func tree() throws -> (root: URL, contents: URL, handling: PlannedHandling) {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-set-aside-\(UUID().uuidString)", directoryHint: .isDirectory)
    let contents = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/saves"), withIntermediateDirectories: true)
    var handling = PlannedHandling(point: .mountType, by: "app.wap:1", handler: nil, steps: [])
    handling.typeName = "swap"
    handling.replacesTarget = true
    handling.writes = ["Resources/saves"]
    return (root, contents, handling)
  }

  @Test(arguments: ["Resources/saves/..", "Resources/saves/.", "Resources/saves/"])
  func aPathWhoseLastPartIsntANameIsRefused(_ asked: String) async throws {
    let (root, contents, handling) = try tree()
    defer { try? FileManager.default.removeItem(at: root) }
    let asides = SetAsides()
    let path = contents.path(percentEncoded: false) + asked
    let error = await #expect(throws: ExecuteFailed.self) {
      try await Builder.setAside(path, of: handling, asides, in: contents)
    }
    #expect(error?.description.contains("its last part is ., .. or empty") == true)
    // Nothing was moved: Resources and its saves are where they were.
    #expect(
      FileManager.default.fileExists(
        atPath: contents.appending(path: "Resources/saves").path(percentEncoded: false)))
    #expect(await asides.putBack().isEmpty)
  }

  /// Two mount types on one RUN: `swap`, placed second, sets `Resources/saves` aside; the
  /// build is cancelled while the command runs; `swap` is removed first, and what it set
  /// aside put back, before `observer`'s remove step, which says what it finds.
  /// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside" - wrappa puts it back once the mount's last remove step has run, whatever happened
  @Test func aCancelledBuildPutsBackWhatWasSetAside() async throws {
    let folder = try temporaryFolder("set-aside-cancel")
    defer { FixtureTree.remove(folder) }
    try """
    REGISTER MOUNT-TYPE observer bin/types
    REGISTER MOUNT-TYPE swap bin/types
    APP --default-id=com.example.set-aside-cancel
    RUN mkdir -p Resources/saves && echo original > Resources/saves/original.txt
    RUN --mount=type=observer,target=Resources/observer \\
        --mount=type=swap,target=Resources/saves echo running && sleep 300
    LAUNCH /usr/bin/true
    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let rules = folder.appending(path: "rules.json")
    try """
    [{"when": {"action": "signature"}, "answer": {"signature": {"settings": {"type": "object", "properties": {"target": {"type": "string", "format": "wrappa:app-relative-path"}}, "required": ["target"], "additionalProperties": false}, "used-in": ["build"], "replaces-target": true}}},
     {"when": {"action": "describe", "name": "observer"},
      "answer": {"place": [], "remove": [{"execute": {"observe": "Resources"}, "needs": {}}], "writes": ["Resources/observer"]}},
     {"when": {"action": "describe", "name": "swap"},
      "answer": {"place": [{"execute": {"swap": "Resources/saves"}, "needs": {}}], "remove": [{"execute": {"unswap": "Resources/saves"}, "needs": {}}], "writes": ["Resources/saves"]}},
     {"when": {"action": "execute", "input": {"swap": "Resources/saves"}},
      "do": [{"request": {"action": "set-aside", "path": "${REQUEST_TREE}/Resources/saves"}, "expect": {"ok": true}},
             {"sh": "mkdir \\"$TREE/Resources/saves\\" && echo swapped > \\"$TREE/Resources/saves/swapped.txt\\""}],
      "answer": {}},
     {"when": {"action": "execute", "input": {"unswap": "Resources/saves"}},
      "do": [{"sh": "rm -rf \\"$TREE/Resources/saves\\""}], "answer": {}},
     {"when": {"action": "execute", "input": {"observe": "Resources"}},
      "do": [{"sh": "if [ -e \\"$TREE/Resources/saves/original.txt\\" ] && ! ls -a \\"$TREE/Resources\\" | grep -q wrappa-set-aside; then echo 'observed: put back'; else echo 'observed: not put back'; fi"}],
      "answer": {}}]
    """.write(to: rules, atomically: true, encoding: .utf8)
    try HandlerUses.writeRulesScript(
      at: folder.appending(path: "bin/types"), rules: rules, placeholders: [:])
    var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
    configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
    let wrappa = try Wrappa(configuration: configuration).withHelloTimeLimit(testHelloTimeLimit)
    var request = BuildRequest(file: folder.appending(path: "app.wap"))
    request.access.paths = [folder]
    request.destination = .init(folder.appending(path: "Out/Built.app"))

    let build = wrappa.startBuild(request)
    var observed: [String] = []
    for try await event in build.events where event.kind == .output {
      let line = event.fields["line"]?.stringValue ?? ""
      if line == "running" { build.cancel() }
      if line.hasPrefix("observed: ") { observed.append(line) }
    }
    await #expect(throws: CancellationError.self) { try await build.result }
    killLeftovers(of: folder)
    #expect(observed == ["observed: put back"])
  }

  @Test func aPathItsWritesNameIsSetAside() async throws {
    let (root, contents, handling) = try tree()
    defer { try? FileManager.default.removeItem(at: root) }
    let asides = SetAsides()
    let saves = contents.appending(path: "Resources/saves")
    try await Builder.setAside(
      saves.path(percentEncoded: false), of: handling, asides, in: contents)
    #expect(!FileManager.default.fileExists(atPath: saves.path(percentEncoded: false)))
    #expect(await asides.putBack().isEmpty)
    #expect(FileManager.default.fileExists(atPath: saves.path(percentEncoded: false)))
  }
}
