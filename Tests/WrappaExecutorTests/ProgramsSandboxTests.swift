import Foundation
import Testing
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaExecutor

/// A program a step uses runs in its sandbox with what resolving it allowed.
/// @see docs/isolation.md § "How one is resolved"
@Suite struct ProgramsSandboxTests {
  let root: URL
  let tree: URL
  let temporary: URL

  init() throws {
    root = Access.realPath(
      FileManager.default.temporaryDirectory
        .appending(path: "wrappa-programs-run-\(UUID().uuidString)", directoryHint: .isDirectory))
    tree = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
  }

  /// Runs a command in a step's sandbox that allows these programs, on the step's `PATH`.
  func run(_ command: String, programs: [ResolvedProgram], path: [String], links: Bool = true)
    async throws -> (Int32, [String])
  {
    let allowed = programs.map(\.allowed)
    let lines = Lines()
    let status = try await ProgramRunner.run(
      "/bin/sh", arguments: ["-c", command],
      environment: [
        "PATH": path.joined(separator: ":"), "HOME": temporary.path, "TMPDIR": temporary.path,
      ],
      workingDirectory: tree,
      sandbox: SandboxProfile(
        readWrite: [tree.deletingLastPathComponent(), temporary],
        readOnly: allowed.flatMap(\.paths).map { URL(fileURLWithPath: $0) },
        exact: links ? allowed.flatMap(\.exact).map { URL(fileURLWithPath: $0) } : []),
      containment: root.appending(path: "containment-\(UUID().uuidString)")
    ) { _, line in lines.append(line) }
    return (status, lines.all)
  }

  /// dyld opens a library by the path that names it, through Homebrew's `opt/` link,
  /// which the sandbox checks as well as where it leads.
  @Test func aLibraryReachedThroughALinkLoads() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    do {
      try await LinkedLibraries.make(in: root)
    } catch {
      try Test.cancel("can't compile here: \(error)")
    }
    let tool = root.appending(path: "bin/tool").path(percentEncoded: false)
    let resolver = ProgramResolver(searchPath: [], access: Access())
    let program = try #require(try resolver.resolve(tool))
    let path = ProgramResolver.macOSFolders
    #expect(try await run(tool, programs: [program], path: path).0 == 42)
    // Without the link allowed, dyld is refused it.
    #expect(try await run(tool, programs: [program], path: path, links: false).0 != 42)
  }

  /// docs/isolation.md § "How one is resolved" - one of Apple's `xcrun` stubs, named bare,
  /// runs as the developer folder's program, which its sandbox allows, where this Mac has
  /// developer tools.
  @Test func anXcrunStubsProgramRunsInTheSandbox() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    guard ProgramResolver.activeDeveloperFolder() != nil,
      MachO.links(URL(fileURLWithPath: "/usr/bin/git"), library: "/usr/lib/libxcselect.dylib")
    else {
      try Test.cancel("no developer tools here")
    }
    let resolver = ProgramResolver(searchPath: ProgramResolver.macOSFolders, access: Access())
    let git = try #require(try resolver.resolve("git"))
    let (status, lines) = try await run(
      "git --version", programs: [git], path: resolver.stepSearchPath(programs: [git]))
    #expect(status == 0, "\(lines)")
    #expect(lines.first?.hasPrefix("git version") == true)
    // Xcode's `python3` works out its own real path as it starts.
    if let python = try? resolver.resolve("python3") {
      let (status, lines) = try await run(
        "python3 -c 'print(6 * 7)'", programs: [python],
        path: resolver.stepSearchPath(programs: [python]))
      #expect(status == 0, "\(lines)")
      #expect(lines.last == "42")
    }
  }
}
