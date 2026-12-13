import Foundation
import Testing

@testable import WrappaExtensionKit

/// `step.download(_:checksum:headers:)`: its headers recorded with the `downloads` need
/// when planned, and the work's request naming the path alone.
/// @see docs/extensions/extension-protocol.md § "A download's headers"
@Suite struct KitDownloadHeadersTests {
  /// Declares a download with headers, and one without.
  struct FetchesBlob: WrappaInstruction {
    static let keyword = "FETCHES-BLOB"
    static let usableIn: Set<Use> = [.build]
    func body(_ step: any StepContext) async throws {
      _ = try await step.download(
        "https://ghcr.io/v2/x/blobs/sha256:aa", checksum: nil,
        headers: ["Authorization": "Bearer QQ=="])
      _ = try await step.download("https://example.com/plain.zip", checksum: nil)
      try await step.work("fetch") {}
    }
  }

  /// Answers every request with a path, and keeps what it was asked.
  final class RecordingPeer: HandlerPeer, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [(String, [String: JSONValue])] = []
    var requests: [(String, [String: JSONValue])] { lock.withLock { asked } }

    func request(_ action: String, _ properties: [String: JSONValue]) async throws
      -> [String: JSONValue]
    {
      lock.withLock { asked.append((action, properties)) }
      return ["path": "/tmp/downloads/blob"]
    }
  }

  @Test func theHeadersAreRecordedWithTheNeedWhenPlanned() async {
    let server = HandlerServer(handlers: [FetchesBlob.self], revision: nil)
    let response = await server.answer(
      HandlerRequest(
        id: "d1", provider: .instruction, action: "describe", phase: .plan,
        name: FetchesBlob.keyword,
        properties: [
          "instruction": .string(FetchesBlob.keyword), "options": [], "arguments": [],
          "context": ["used-in": "build"],
        ]), peer: RecordingPeer())
    #expect(response.error == nil)
    let downloads = response.properties["statements"]?.arrayValue?.first?["needs"]?["downloads"]
    #expect(
      downloads
        == [
          [
            "path": "https://ghcr.io/v2/x/blobs/sha256:aa",
            "headers": ["Authorization": "Bearer QQ=="],
          ],
          ["path": "https://example.com/plain.zip"],
        ])
  }

  @Test func theWorkAsksForItByItsPathAlone() async throws {
    let peer = RecordingPeer()
    let work = KitWorkContext(
      phase: .build, usedIn: .build, folder: nil, tree: nil, granted: [:], peer: peer)
    let file = try await work.download(
      "https://ghcr.io/v2/x/blobs/sha256:aa", checksum: nil,
      headers: ["Authorization": "Bearer QQ=="])
    #expect(file.path == "/tmp/downloads/blob")
    #expect(peer.requests.map(\.0) == ["download"])
    #expect(peer.requests.first?.1 == ["path": "https://ghcr.io/v2/x/blobs/sha256:aa"])
  }

  /// A context that offers only `download(_:checksum:)` takes one with no headers.
  struct OldContext: StepContext {
    var phase: Phase { .build }
    var usedIn: Use { .build }
    func tree() throws -> URL { URL(fileURLWithPath: "/") }
    func fsAccess(_ path: String, checksum: String?) async throws -> URL {
      URL(fileURLWithPath: path)
    }
    func download(_ path: String, checksum: String?) async throws -> URL {
      URL(fileURLWithPath: "/old")
    }
    func call(_ instruction: String, options: [CallOption], arguments: [JSONValue]) async throws {}
    func signal(_ name: String, fields: [String: Schema]) async throws -> SignalHandle {
      SignalHandle(name: name) { _ in }
    }
    func work(_ label: String, _ body: @Sendable () async throws -> Void) async throws {}
    func runProgram(_ executable: String, arguments: [String], environment: [String: String])
      async throws -> Int32
    { 0 }
    func refuse(_ message: String) -> any Error { Refusal(message) }
    func process(ready: Bool, stop: JSONValue?) async throws {}
    func started(_ path: String, pid: Int32) async throws {}
    func ready() async throws {}
    func belongsTo(_ pids: [Int32], process: Int) async throws {}
    func setAside(_ path: String) async throws {}
  }

  @Test func noHeadersIsTheDownloadWithoutThem() async throws {
    let file = try await OldContext().download("https://example.com/a", checksum: nil, headers: [:])
    #expect(file.path == "/old")
    await #expect(throws: (any Error).self) {
      try await OldContext().download("https://example.com/a", checksum: nil, headers: ["A": "b"])
    }
  }
}
