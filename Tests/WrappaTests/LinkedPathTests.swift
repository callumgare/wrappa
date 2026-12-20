import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// A project in a temporary folder, which is under `/var/folders`, a link to
/// `/private/var/folders`, and a link to it beside it: the same folder reached two ways.
private struct LinkedProject {
  let real: URL
  let link: URL
  let wrappa: Wrappa

  init(_ app: String) throws {
    let made = try temporaryFolder("linked-paths")
    real = made.appending(path: "project", directoryHint: .isDirectory)
    link = made.appending(path: "link", directoryHint: .isDirectory)
    let manager = FileManager.default
    try manager.createDirectory(
      at: real.appending(path: "disc"), withIntermediateDirectories: true)
    try app.write(to: real.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    try "#!/bin/sh\n".write(to: real.appending(path: "hello.sh"), atomically: true, encoding: .utf8)
    try "setup\n".write(
      to: real.appending(path: "disc/setup.txt"), atomically: true, encoding: .utf8)
    try manager.createSymbolicLink(at: link, withDestinationURL: real)
    var configuration = Configuration(caches: .isolated(at: made.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    wrappa = try Wrappa(configuration: configuration)
  }

  /// The project's folder as the kernel names it: `/private/var/folders/…`.
  var realPath: String {
    guard let resolved = realpath(real.path(percentEncoded: false), nil) else { return "" }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  func remove() { try? FileManager.default.removeItem(at: real.deletingLastPathComponent()) }

  /// A request for the project's `.wap` file through the link, which may read the project.
  func request() -> BuildRequest {
    var request = BuildRequest(file: link.appending(path: "app.wap"))
    request.access = .init(paths: [link])
    return request
  }

  /// The source of the plan's one `ADD`, as the plan writes it.
  func addedSource(_ request: BuildRequest) async throws -> String? {
    let plan = try testJSON(try await wrappa.plan(request).json)
    // docs/building/planning.md § "Values" - a path span's value is the path in full.
    guard case .array(let statements)? = plan["statements"],
      case .array(let runs)? = plan["run-order"]
    else { return nil }
    let adds = statements.filter { $0["instruction"] == .string("ADD") }.compactMap { $0["id"] }
    for run in runs where adds.contains(run["statement"] ?? .null) {
      if case .array(let values)? = run["values"], case .string(let source)? = values.first {
        return source
      }
    }
    return nil
  }
}

/// A path wrappa is given has its links followed, so a plan holds the real path however
/// the folder was reached, `/private` included.
/// @see docs/wrapp/paths.md § "Paths given to wrappa"
@Suite struct LinkedPathTests {
  @Test func aWapFileReachedThroughALinkIsPlannedInItsRealFolder() async throws {
    let project = try LinkedProject(
      "APP --default-id=com.example.linked\nADD hello.sh MacOS/hello\nLAUNCH MacOS/hello\n")
    defer { project.remove() }
    #expect(project.realPath.hasPrefix("/private/"))
    let source = try await project.addedSource(project.request())
    #expect(source == project.realPath + "/hello.sh")
  }

  @Test func anInputsPathGivenAsTextThroughALinkIsItsRealPath() async throws {
    let project = try LinkedProject(
      """
      INPUT disc --kind=host-relative-path
      APP --default-id=com.example.linked
      ADD ${input.disc}/setup.txt Resources/setup.txt
      LAUNCH /usr/bin/true

      """)
    defer { project.remove() }
    var request = project.request()
    request.inputs["disc"] = .text(project.link.appending(path: "disc").path(percentEncoded: false))
    let source = try await project.addedSource(request)
    #expect(source == project.realPath + "/disc/setup.txt")
  }

  @Test func anInputsPathGivenAsAURLThroughALinkIsItsRealPath() async throws {
    let project = try LinkedProject(
      """
      INPUT disc --kind=host-relative-path
      APP --default-id=com.example.linked
      ADD ${input.disc}/setup.txt Resources/setup.txt
      LAUNCH /usr/bin/true

      """)
    defer { project.remove() }
    var request = project.request()
    request.inputs["disc"] = .hostRelativePath(project.link.appending(path: "disc"))
    let source = try await project.addedSource(request)
    #expect(source == project.realPath + "/disc/setup.txt")
  }
}

/// A path written in a `.wap` file has `.` and `..` taken out by its text alone, and keeps
/// `/private`, which Foundation's `standardizedFileURL` would take off.
/// @see docs/wrapp/paths.md § "Paths given to wrappa" - kept otherwise as written
@Suite struct NormalizedPathTests {
  @Test(arguments: [
    ("/private/var/folders", "/private/var/folders"),
    ("/private/tmp/", "/private/tmp"),
    ("/a/./b/../c", "/a/c"),
    ("/a//b", "/a/b"),
    ("/..", "/"),
    ("/", "/"),
  ])
  func aPathIsNormalizedByItsTextAlone(path: String, normalized: String) {
    #expect(HostPath.normalized(path) == normalized)
  }

  @Test func aRelativePathInAPrivateFolderKeepsPrivate() {
    let full = HostPath.full("x/../y.txt", folder: URL(fileURLWithPath: "/private/var/folders"))
    #expect(full == "/private/var/folders/y.txt")
  }

  @Test func aTrailingSlashWrittenIsKept() {
    #expect(
      HostPath.full("assets/", folder: URL(fileURLWithPath: "/private/tmp"))
        == "/private/tmp/assets/")
  }

  /// A path's folders followed and its name kept: a link at the path itself is named, not
  /// what it leads to, and both keep `/private`.
  @Test func aRealPathCanLeaveItsLastPartAsWritten() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "linked-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { FixtureTree.remove(folder) }
    let real = Access.realPath(folder)
    try FileManager.default.createDirectory(
      at: real.appending(path: "there"), withIntermediateDirectories: true)
    let link = real.appending(path: "link")
    try FileManager.default.createSymbolicLink(
      at: link, withDestinationURL: real.appending(path: "there"))
    #expect(Access.realPath(link, followingLast: false) == link)
    #expect(Access.realPathText(link) == real.appending(path: "there").path(percentEncoded: false))
  }
}
