import Foundation
import Testing

/// A folder of `.wap` files for `wrappa fmt` to work on, removed after the test.
private struct Folder {
  let url = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-fmt-\(UUID().uuidString)", directoryHint: .isDirectory)

  /// Writes a file, making the folders it's in.
  func write(_ path: String, _ text: String) throws {
    let file = url.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
  }

  func read(_ path: String) throws -> String {
    try String(contentsOf: url.appending(path: path), encoding: .utf8)
  }

  func remove() { try? FileManager.default.removeItem(at: url) }
}

private let unformatted = "stage a\nrun echo a\nend\n"
private let formatted = "STAGE a\n  RUN echo a\nEND\n"

/// `wrappa fmt` through the command: files formatted in place, a folder searched, and
/// `--check`'s exit codes.
@Suite struct FmtTests {
  /// @see docs/cli/fmt.md § "wrappa fmt"
  @Test func formatsAFileInPlace() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("app.wap", unformatted)
    let ran = try await runWrappa(["fmt", "app.wap"], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(try folder.read("app.wap") == formatted)
  }

  /// @see docs/cli/fmt.md § "wrappa fmt" - a folder searched, with the folders inside it, for
  /// files ending in `.wap`.
  @Test func searchesAFolderForWapFiles() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("app.wap", unformatted)
    try folder.write("modules/tools.wap", unformatted)
    try folder.write("notes.txt", unformatted)
    try folder.write("app", unformatted)
    try folder.write(".hidden/app.wap", unformatted)
    let ran = try await runWrappa(["fmt", "."], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(try folder.read("app.wap") == formatted)
    #expect(try folder.read("modules/tools.wap") == formatted)
    #expect(try folder.read("notes.txt") == unformatted)
    #expect(try folder.read("app") == unformatted)
    #expect(try folder.read(".hidden/app.wap") == unformatted)
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 1 for `fmt --check` finding a file
  /// that isn't formatted.
  @Test func checkNamesEachUnformattedFileAndFails() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("app.wap", formatted)
    try folder.write("modules/tools.wap", unformatted)
    let ran = try await runWrappa(["fmt", "--check", "."], in: folder.url)
    #expect(ran.status == 1)
    #expect(ran.output == "modules/tools.wap\n")
    #expect(try folder.read("modules/tools.wap") == unformatted)
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - 0 when it succeeded.
  @Test func checkPassesWhenEveryFileIsFormatted() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("app.wap", formatted)
    let ran = try await runWrappa(["fmt", "--check", "app.wap"], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.isEmpty)
  }

  /// @see docs/cli/fmt.md § "wrappa fmt" - a file that doesn't parse isn't formatted.
  @Test func aFileThatDoesntParseFailsAndTheRestAreFormatted() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("a.wap", "STAGE a\n")
    try folder.write("b.wap", unformatted)
    let ran = try await runWrappa(["fmt", "."], in: folder.url)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("a.wap:1:1: error[unclosed-body]: "), "\(ran.errorOutput)")
    #expect(try folder.read("a.wap") == "STAGE a\n")
    #expect(try folder.read("b.wap") == formatted)
  }

  @Test func aLinkedWapFileIsWrittenThroughAndKept() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("real/source.txt", unformatted)
    try FileManager.default.createSymbolicLink(
      at: folder.url.appending(path: "app.wap"),
      withDestinationURL: folder.url.appending(path: "real/source.txt"))
    try FileManager.default.createDirectory(
      at: folder.url.appending(path: "sub"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: folder.url.appending(path: "sub/tools.wap").path(percentEncoded: false),
      withDestinationPath: "../real/source.txt")
    let ran = try await runWrappa(["fmt", "."], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(try folder.read("real/source.txt") == formatted)
    for link in ["app.wap", "sub/tools.wap"] {
      let path = folder.url.appending(path: link).path(percentEncoded: false)
      #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil)
    }
  }

  /// @see docs/cli/fmt.md § "wrappa fmt" - a path that names nothing is reported, and the rest
  /// are formatted.
  @Test func aMissingPathFailsAndTheRestAreFormatted() async throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("good.wap", unformatted)
    let ran = try await runWrappa(["fmt", "nope", "good.wap"], in: folder.url)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("nope"))
    #expect(try folder.read("good.wap") == formatted)
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 2 when the command line is wrong.
  @Test func needsAPath() async throws {
    #expect(try await runWrappa(["fmt"], in: nil).status == 2)
  }
}
