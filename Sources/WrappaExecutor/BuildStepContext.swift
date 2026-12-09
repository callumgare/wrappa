import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What an instruction's body is given when its step is built: its needs checked again
/// as they're used, and its work done in the stage's tree, sandboxed to what it needs
/// (docs/extensions/executable-handlers.md § "When it's built").
package actor BuildStepContext: CoreStepContext {
  /// The tree's `Contents/` folder.
  package let contents: URL
  package let access: Access
  /// The step's temporary folder, made for it and removed after it.
  package let temporary: URL
  /// The trees of the stages built before it, their `Contents/` folders, by name.
  package let stages: [String: URL]
  /// What downloads its URLs; nil where nothing may be downloaded.
  package let downloader: Downloader?
  private let onOutput: @Sendable (OutputStream, String) -> Void
  private var network = false
  private var reads: [URL] = []
  /// What each download got, by its URL: the hash a download without a checksum adds to
  /// the step's key (docs/building/layers.md § "What a source adds to a key").
  package private(set) var downloaded: [String: Checksum] = [:]

  package init(
    contents: URL, access: Access, temporary: URL, stages: [String: URL] = [:],
    downloader: Downloader? = nil,
    onOutput: @escaping @Sendable (OutputStream, String) -> Void
  ) {
    self.contents = contents
    self.access = access
    self.temporary = temporary
    self.stages = stages
    self.downloader = downloader
    self.onOutput = onOutput
  }

  package nonisolated var phase: Phase { .build }
  package nonisolated var usedIn: Use { .build }

  package nonisolated func tree() throws -> URL { contents }

  /// Checked again as it's read, as a link can change between planning and the step
  /// (docs/isolation.md § "When it's checked").
  package func fsAccess(_ path: String, checksum: String?) async throws -> URL {
    let url = URL(fileURLWithPath: path)
    if checksum == nil && !access.allows(url) {
      throw Refusal("\(path) is outside the app, and nothing allows reading it")
    }
    reads.append(url)
    return url
  }

  /// Checked again when built, as planning did (docs/isolation.md § "When it's checked").
  package func requestAccess(_ url: String, pinned: Bool) async throws {
    if !pinned && !access.allowsRequest(url) {
      throw Refusal("\(url) isn't allowed, and isn't pinned by a checksum: nothing requests it")
    }
  }

  package func download(_ url: String, checksum: String?, mirrors: [String], name: String)
    async throws -> URL
  {
    guard let downloader else { throw Refusal("nothing may be downloaded here") }
    var pinned: Checksum?
    if let checksum {
      guard let parsed = Checksum(checksum) else {
        throw Refusal("\(checksum) isn't a checksum: it's written sha256:<hex>")
      }
      pinned = parsed
    }
    let folder = temporary.appending(
      path: "downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
    let target = folder.appending(path: name)
    let got = try await downloader.download(
      url, checksum: pinned, mirrors: mirrors, to: target,
      scratch: temporary.appending(path: "cache-clones", directoryHint: .isDirectory))
    downloaded[url] = got
    return target
  }

  package func networkAccess() async throws {
    network = true
  }

  package nonisolated func work(_ label: String, _ body: @Sendable () async throws -> Void)
    async throws
  {
    try await body()
  }

  package func runProgram(
    _ executable: String, arguments: [String], environment: [String: String]
  ) async throws -> Int32 {
    // The app's whole tree may be written, `..` from Contents/ being its top level
    // (docs/isolation.md § "Inside and outside the app").
    // It may read and run what the build may read outside the app: its allowed paths, and
    // what it declared (docs/isolation.md § "RUN's sandbox"). `*` allows any path.
    let allowed =
      access.allowsAnyPath
      ? [URL(fileURLWithPath: "/")]
      : access.paths.map { URL(fileURLWithPath: $0) }
    let sandbox = SandboxProfile(
      readWrite: [contents.deletingLastPathComponent(), temporary], readOnly: reads + allowed,
      network: network)
    return try await ProgramRunner.run(
      executable, arguments: arguments, environment: environment, workingDirectory: contents,
      sandbox: sandbox, temporaryFolder: temporary, onOutput: onOutput)
  }

  package nonisolated func refuse(_ message: String) -> any Error {
    Refusal(message)
  }

  package func recordApp(_ record: AppRecord) async throws {}

  package nonisolated func notYetSupported(_ what: String) -> any Error {
    Refusal("\(what) isn't supported yet")
  }

  package nonisolated func problem(_ check: String, _ message: String) -> any Error {
    Refusal(message)
  }

  package nonisolated func temporaryFolder() throws -> URL { temporary }

  /// docs/wrappfile/paths.md § "`stage://`" - a stage it names is built first.
  package nonisolated func stageContents(_ stage: String) throws -> URL {
    guard let contents = stages[stage] else {
      throw Refusal("the stage \(stage) hasn't been built before this step")
    }
    return contents
  }
}
