import Testing

@testable import WrappaExtensionKit

/// @see docs/wrappfile/instructions.md § "RUN" - it's a word, or an object: split at commas,
/// a setting given more than once in the word is a list in the object, and one given bare
/// is true
@Suite struct MountSpecTests {
  @Test func readsAWordSplitAtCommas() throws {
    let spec = try MountSpec.parse("type=bind,source=assets/setup.iss,target=setup.iss")
    #expect(spec.kind == .bind)
    #expect(spec.source == "assets/setup.iss")
    #expect(spec.target == "setup.iss")
  }

  @Test func readsABareSettingAsTrue() throws {
    let spec = try MountSpec.parse("type=store,source=downloads,target=dl/,snapshot")
    #expect(spec.snapshot)
    #expect(spec.rebuildOnContentsChange)
  }

  @Test func readsASettingGivenTwiceAsAList() throws {
    let hash = String(repeating: "A", count: 64)
    let spec = try MountSpec.parse(
      .string(
        "type=fetch,url=https://a.example/x.zip,mirror=https://b.example/x.zip,"
          + "mirror=https://c.example/x.zip,sha256=\(hash),target=x.zip"))
    #expect(spec.mirrors == ["https://b.example/x.zip", "https://c.example/x.zip"])
    #expect(spec.sha256 == String(repeating: "a", count: 64))
  }

  @Test func readsAnObjectAsTheWordWouldBe() throws {
    let spec = try MountSpec.parse([
      "type": "bind", "source": "assets/setup, v2.iss", "target": "setup.iss",
    ])
    #expect(spec.kind == .bind)
    #expect(spec.source == "assets/setup, v2.iss")
  }

  @Test func readsUnpackAsAllOrAPath() throws {
    let hash = String(repeating: "0", count: 64)
    let all = try MountSpec.parse(
      .string("type=fetch,url=https://a.example/x.zip,sha256=\(hash),unpack=true,target=x/"))
    #expect(all.unpack == .all)
    let one = try MountSpec.parse(
      .string("type=fetch,url=https://a.example/x.zip,sha256=\(hash),unpack=a/b.txt,target=b"))
    #expect(one.unpack == .path("a/b.txt"))
  }

  @Test func namesAStoreOrAPathInOne() throws {
    #expect(
      try MountSpec.parse("type=store,source=downloads,target=a/").storeSource! == ("downloads", "")
    )
    let inStore = try MountSpec.parse("type=store,source=store://sign-in/config,target=a/")
    #expect(inStore.storeSource! == ("sign-in", "config"))
  }

  @Test(arguments: [
    "source=a,target=b",  // no type
    "type=tmpfs,target=b",  // not a type
    "type=wine::drive,target=b",  // a module's, which needs REGISTER MOUNT-TYPE
    "type=bind,source=a",  // no target
    "type=bind,target=b",  // no source
    "type=fetch,url=https://a.example/x,target=b",  // no sha256
    "type=fetch,url=https://a.example/x,sha256=abc,target=b",  // not a SHA-256
    "type=bind,source=a,target=b,rw",  // a setting bind doesn't have
    "type=bind,,target=b",  // an empty setting
  ])
  func refusesWhatIsntAMount(word: String) {
    #expect(throws: MountProblem.self) { try MountSpec.parse(.string(word)) }
  }
}
