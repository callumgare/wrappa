import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// docs/swift-api.md § "Configuring" - `init` throws only for a configuration that can't
/// work, such as a cache folder that can't be written.
@Suite struct ConfiguringTests {
  @Test func aCachesFolderThatCantBeWrittenIsRefused() throws {
    let folder = try temporaryFolder("configuring")
    defer {
      chmod(folder.path(percentEncoded: false), 0o755)
      FixtureTree.remove(folder)
    }
    let locked = folder.appending(path: "locked", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    chmod(locked.path(percentEncoded: false), 0o555)
    defer { chmod(locked.path(percentEncoded: false), 0o755) }
    let file = folder.appending(path: "file")
    try Data().write(to: file)
    for caches in [
      locked, locked.appending(path: "not/there/yet"), file, file.appending(path: "caches"),
    ] {
      #expect("\(caches.path(percentEncoded: false))") {
        try Wrappa(configuration: .init(caches: .isolated(at: caches)))
      } throws: { ($0 as? WrappaError)?.code == .invalidRequest }
    }
    // One that isn't there yet, under a folder that can be written, is fine.
    _ = try Wrappa(
      configuration: .init(caches: .isolated(at: folder.appending(path: "new/caches"))))
  }
}

/// docs/swift-api.md § "Describing a build" - `BuildRequest` is a value, `Sendable` and
/// `Codable`.
@Suite struct BuildRequestCodingTests {
  @Test func encodesAndDecodesEveryField() throws {
    var request = BuildRequest(wrappfile: URL(filePath: "/tmp/Drift/Wrappfile"))
    request.target = "game"
    request.inputs = [
      "disc-1": .hostRelativePath(URL(filePath: "/Users/me/disc-1")), "edition": "cd",
      "updates": .value(["taffy-sort"]), "patches": .url(URL(string: "https://example.com/p")!),
    ]
    request.access = .init(
      paths: [URL(filePath: "/tmp/bundle")], anyPath: true,
      requests: ["https://example.com/patches/"])
    request.app = .init(id: "com.example.drift", icon: URL(filePath: "/tmp/Drift.icns"))
    request.signing = .identity("Developer ID Application: Someone")
    request.cache = .off
    request.lockWait = .seconds(90)
    request.outputEvents = false
    request.destination = .init(URL(filePath: "/Applications/Drift.app"), replacing: .anything)
    let data = try JSONEncoder().encode(request)
    let decoded = try JSONDecoder().decode(BuildRequest.self, from: data)
    #expect(decoded.wrappfile == request.wrappfile)
    #expect(decoded.target == "game")
    #expect(decoded.inputs == request.inputs)
    #expect(decoded.access == request.access)
    #expect(decoded.app == request.app)
    #expect(decoded.signing == request.signing)
    #expect(decoded.cache == .off)
    #expect(decoded.lockWait == .seconds(90))
    #expect(decoded.outputEvents == false)
    #expect(decoded.destination == request.destination)
  }

  @Test func readsWhatsLeftOutAsTheDefaults() throws {
    let json = """
      {"wrappfile": "file:///tmp/Wrappfile", "signing": "ad-hoc",
       "inputs": {"edition": {"text": "cd"}},
       "destination": {"url": "file:///Applications/Drift.app"}}
      """
    let request = try JSONDecoder().decode(BuildRequest.self, from: Data(json.utf8))
    #expect(request.wrappfile == URL(filePath: "/tmp/Wrappfile"))
    #expect(request.target == nil)
    #expect(request.inputs == ["edition": .text("cd")])
    #expect(request.signing == .adHoc)
    #expect(request.cache == .all)
    #expect(request.lockWait == .seconds(30 * 60))
    #expect(request.outputEvents)
    #expect(request.destination?.replacing == .sameBundleID)
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(
        BuildRequest.self,
        from: Data(#"{"wrappfile": "file:///tmp/W", "signing": "maybe"}"#.utf8))
    }
  }
}

extension WrappaTestSupport.JSONValue {
  /// The value with a key removed from every object in it, however deep.
  func removingKey(_ key: String) -> Self {
    switch self {
    case .object(let fields):
      .object(fields.filter { $0.key != key }.mapValues { $0.removingKey(key) })
    case .array(let items): .array(items.map { $0.removingKey(key) })
    default: self
    }
  }
}
