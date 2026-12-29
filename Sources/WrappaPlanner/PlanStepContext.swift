import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What an instruction's body is given when its use is planned: its needs are checked
/// and recorded, and its work is skipped (docs/extensions/swift-handlers.md
/// § "Writing a handler in Swift").
actor PlanStepContext: CoreStepContext {
  let request: PlanningRequest
  /// What the build may reach: what the caller allows, and what its inputs name.
  let access: Access
  let folder: URL
  let at: SourceLocation
  /// What an `APP` recorded.
  private(set) var app: AppRecord?
  private(set) var reads: [URL] = []
  private(set) var network = false
  /// Whether it downloads something no checksum pins, so its key is worked out when built.
  private(set) var unpinnedDownload = false
  /// The programs it uses outside macOS, as resolved, and its `PATH`, when it runs a
  /// command (docs/isolation.md § "Programs a step uses").
  private(set) var programs: [ResolvedProgram]?
  private(set) var searchPath: [String]?

  /// The paths and URLs registered schemes download for the step, not wrappa
  /// (docs/extensions/extension-points.md § "Downloading").
  let handledDownloads: Set<String>
  /// Whether a command runner runs the step's command itself, so its words name no
  /// program wrappa looks for (docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER").
  let commandHandled: Bool
  /// The programs the plan's steps have looked up so far.
  let lookups: ProgramLookups

  init(
    request: PlanningRequest, access: Access, folder: URL, at: SourceLocation,
    handledDownloads: Set<String> = [], commandHandled: Bool = false,
    lookups: ProgramLookups = ProgramLookups()
  ) {
    self.lookups = lookups
    self.handledDownloads = handledDownloads
    self.commandHandled = commandHandled
    self.request = request
    self.access = access
    self.folder = folder
    self.at = at
  }

  nonisolated var phase: Phase { .plan }
  nonisolated var usedIn: Use { .build }

  nonisolated func tree() throws -> URL {
    throw Refusal("the tree doesn't exist yet when a build is planned")
  }

  /// A path of the Mac's may be read when it's allowed or pinned by a checksum
  /// (docs/isolation.md § "Paths outside the app"); planning checks it's there.
  func fsAccess(_ path: String, checksum: String?) async throws -> URL {
    let full = URL(fileURLWithPath: HostPath.full(path, folder: folder))
    let shown = full.path(percentEncoded: false)
    if checksum == nil && !access.allows(full) {
      // Named by where it really is, as a link may lead out of an allowed folder.
      let real = Access.realPath(full).path(percentEncoded: false)
      let named = real == shown ? shown : "\(shown) (\(real))"
      throw Problem(
        check: "path-not-allowed",
        message:
          "\(named) is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input",
        location: at)
    }
    guard FileManager.default.fileExists(atPath: shown) else {
      throw Problem(check: "file-missing", message: "\(shown) isn't there", location: at)
    }
    reads.append(full)
    return full
  }

  /// docs/isolation.md § "Requests wrappa makes" - a request is allowed, pinned by a
  /// checksum, or beneath an input's URL; one that isn't fails the plan, saying how it
  /// could be.
  func requestAccess(_ url: String, pinned: Bool) async throws {
    if pinned { return }
    unpinnedDownload = true
    // A registered scheme's handler makes the request, allowed by what it said it needs.
    if !handledDownloads.contains(url) && !access.allowsRequest(url) {
      throw Problem(
        check: "request-not-allowed",
        message:
          "\(url) may not be requested: allow it (--allow-net-req), pin it with --checksum, or give it as an input",
        location: at)
    }
  }

  nonisolated func download(
    _ url: String, checksum: String?, mirrors: [String], name: String,
    headers: [String: String]
  ) async throws -> URL {
    throw Refusal("a download is made from a step's work, which isn't done when it's planned")
  }

  func networkAccess() async throws {
    network = true
  }

  nonisolated func work(_ label: String, _ body: @Sendable () async throws -> Void) async throws {
  }

  nonisolated func runProgram(
    _ executable: String, arguments: [String], environment: [String: String]
  ) async throws -> Int32 {
    throw Refusal("a program is run from a step's work, which isn't done when it's planned")
  }

  nonisolated func refuse(_ message: String) -> any Error {
    Problem(check: "refused", message: message, location: at)
  }

  func recordApp(_ record: AppRecord) async throws {
    app = record
  }

  nonisolated func problem(_ check: String, _ message: String) -> any Error {
    Problem(check: check, message: message, location: at)
  }

  /// docs/isolation.md § "How one is resolved" - one that isn't found fails the plan,
  /// naming it and the step.
  func usePrograms(_ names: [String]) async throws -> [String] {
    if commandHandled { return [] }
    let key = ProgramLookups.Key(names: names, searchPath: request.searchPath, access: access)
    if let known = lookups.lookup(key) {
      programs = known.programs
      searchPath = known.path
      return known.path
    }
    let resolver = ProgramResolver(searchPath: request.searchPath, access: access)
    var found: [ResolvedProgram] = []
    for name in names {
      do {
        if let program = try resolver.resolve(name), !found.contains(program) {
          found.append(program)
        }
      } catch {
        throw Problem(check: error.check, message: "\(name): \(error.message)", location: at)
      }
    }
    let path = resolver.stepSearchPath(programs: found)
    lookups.keep(ProgramLookups.Found(programs: found, path: path), for: key)
    programs = found
    searchPath = path
    return path
  }

  nonisolated func runProgram(
    _ executable: String, arguments: [String], environment: [String: String], timeout: Double?
  ) async throws -> Int32 {
    throw Refusal("a program is run from a step's work, which isn't done when it's planned")
  }

  nonisolated func startProcess(
    _ executable: String, arguments: [String], environment: [String: String],
    timeout: Double?, mounts: [PlacedMount]
  ) async throws {
    throw Refusal("a process is started from a step's work, which isn't done when it's planned")
  }

  nonisolated func stopProcess(_ name: String) async throws {
    throw Refusal("a process is stopped from a step's work, which isn't done when it's planned")
  }

  nonisolated func waitForProcess(_ name: String) async throws -> Int32 {
    throw Refusal("a process is waited for from a step's work, which isn't done when it's planned")
  }

  nonisolated func downloadedByHandler(_ url: String) -> Bool {
    handledDownloads.contains(url)
  }

  nonisolated func temporaryFolder() throws -> URL {
    throw Refusal("a step's temporary folder is made when it's built")
  }

  nonisolated func stageContents(_ stage: String) throws -> URL {
    throw Refusal("a stage's tree is built after it's planned")
  }

  /// A mount's source is checked as an `ADD`'s is: a bind's path of the Mac's must be
  /// allowed and there; a fetch is pinned by its `sha256`, so it needs nothing allowed
  /// (docs/wrapp/instructions/mount.md § "MOUNT").
  func checkMount(_ mount: MountSpec) async throws {
    switch mount.kind {
    case .bind:
      guard let source = mount.source, StagePath.split(source) == nil,
        StorePath.split(source) == nil
      else { return }
      _ = try await fsAccess(source, checksum: nil)
    case .fetch:
      if let url = mount.url { try await requestAccess(url, pinned: true) }
    case .store:
      return
    }
  }

  nonisolated func placeMounts(_ mounts: [MountSpec]) async throws -> [PlacedMount] {
    throw Refusal("a mount is placed from a step's work, which isn't done when it's planned")
  }

  nonisolated func removeMounts(_ mounts: [PlacedMount]) async {}

  nonisolated func keepMount(_ mount: MountSpec) async throws {
    throw Refusal("a mount is placed from a step's work, which isn't done when it's planned")
  }

  nonisolated func unmount(_ name: String) async throws {
    throw Refusal("a mount is removed from a step's work, which isn't done when it's planned")
  }

  nonisolated func storeFile(_ store: String, path: String) async throws -> URL {
    throw Refusal("a store is read from a step's work, which isn't done when it's planned")
  }
}
