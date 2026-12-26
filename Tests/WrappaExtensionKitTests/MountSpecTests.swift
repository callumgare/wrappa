import Testing

@testable import WrappaExtensionKit

/// @see docs/wrapp/instructions/mount.md § "MOUNT" - its type, and each setting
@Suite struct MountSpecTests {
  @Test func readsAnObject() throws {
    let spec = try MountSpec.parse([
      "type": "bind", "source": "assets/setup, v2.iss", "target": "setup.iss",
    ])
    #expect(spec.kind == .bind)
    #expect(spec.source == "assets/setup, v2.iss")
    #expect(spec.target == "setup.iss")
  }

  @Test func readsAStoresSettings() throws {
    let spec = try MountSpec.parse([
      "type": "store", "source": "downloads", "target": "dl/", "snapshot": true,
    ])
    #expect(spec.snapshot)
    #expect(spec.rebuildOnContentsChange)
  }

  /// @see docs/wrapp/instructions/mount.md § "MOUNT" - a setting given bare is true, and one
  /// given more than once is a list; a value may be a list too
  @Test func readsAMountStatementsOptions() throws {
    let hash = String(repeating: "a", count: 64)
    let use = InstructionUse(
      options: [
        .init(name: "url", value: "https://a.example/x.zip"),
        .init(name: "sha256", value: .string(hash)), .init(name: "unpack", value: nil),
        .init(name: "mirror", value: "https://b.example/x.zip"),
        .init(name: "mirror", value: ["https://c.example/x.zip", "https://d.example/x.zip"]),
        .init(name: "target", value: "a, b/"),
      ], arguments: ["fetch"])
    let spec = try MountSpec.parse(use.mount)
    #expect(spec.kind == .fetch)
    #expect(spec.unpack == .all)
    #expect(spec.target == "a, b/")
    #expect(
      spec.mirrors == [
        "https://b.example/x.zip", "https://c.example/x.zip", "https://d.example/x.zip",
      ])
  }

  @Test func readsUnpackAsAllOrAPath() throws {
    let hash = String(repeating: "0", count: 64)
    let all = try MountSpec.parse([
      "type": "fetch", "url": "https://a.example/x.zip", "sha256": .string(hash),
      "unpack": true, "target": "x/",
    ])
    #expect(all.unpack == .all)
    let one = try MountSpec.parse([
      "type": "fetch", "url": "https://a.example/x.zip", "sha256": .string(hash),
      "unpack": "a/b.txt", "target": "b",
    ])
    #expect(one.unpack == .path("a/b.txt"))
  }

  @Test func namesAStoreOrAPathInOne() throws {
    func source(_ written: JSONValue) throws -> (String, String)? {
      try MountSpec.parse(["type": "store", "source": written, "target": "a/"]).storeSource
    }
    #expect(try source("downloads")! == ("downloads", ""))
    #expect(try source("store://sign-in/config")! == ("sign-in", "config"))
  }

  static let notMounts: [JSONValue] = [
    "type=bind,source=a,target=b",  // text
    ["source": "a", "target": "b"],  // no type
    ["type": "tmpfs", "target": "b"],  // not a type
    ["type": "wine::drive", "target": "b"],  // a module's, which needs REGISTER MOUNT-TYPE
    ["type": "bind", "source": "a"],  // no target
    ["type": "bind", "target": "b"],  // no source
    ["type": "fetch", "url": "https://a.example/x", "target": "b"],  // no sha256
    // Not a SHA-256.
    ["type": "fetch", "url": "https://a.example/x", "sha256": "abc", "target": "b"],
    ["type": "bind", "source": "a", "target": "b", "rw": true],  // a setting bind doesn't have
  ]

  @Test(arguments: notMounts)
  func refusesWhatIsntAMount(_ given: JSONValue) {
    #expect(throws: MountProblem.self) { try MountSpec.parse(given) }
  }
}
