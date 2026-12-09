import Foundation
import Testing

/// A folder of Wrappfiles for `wrappa fmt` to work on, removed after the test.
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
  /// @see docs/cli.md § "wrappa fmt"
  @Test func formatsAFileInPlace() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("Wrappfile", unformatted)
    let ran = try runWrappa(["fmt", "Wrappfile"], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(try folder.read("Wrappfile") == formatted)
  }

  /// @see docs/cli.md § "wrappa fmt" - a folder searched, with the folders inside it, for
  /// files named `Wrappfile` or ending in `.wrappfile`.
  @Test func searchesAFolderForWrappfiles() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("Wrappfile", unformatted)
    try folder.write("modules/tools.wrappfile", unformatted)
    try folder.write("notes.txt", unformatted)
    try folder.write(".hidden/Wrappfile", unformatted)
    let ran = try runWrappa(["fmt", "."], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(try folder.read("Wrappfile") == formatted)
    #expect(try folder.read("modules/tools.wrappfile") == formatted)
    #expect(try folder.read("notes.txt") == unformatted)
    #expect(try folder.read(".hidden/Wrappfile") == unformatted)
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 1 for `fmt --check` finding a file
  /// that isn't formatted.
  @Test func checkNamesEachUnformattedFileAndFails() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("Wrappfile", formatted)
    try folder.write("modules/tools.wrappfile", unformatted)
    let ran = try runWrappa(["fmt", "--check", "."], in: folder.url)
    #expect(ran.status == 1)
    #expect(ran.output == "modules/tools.wrappfile\n")
    #expect(try folder.read("modules/tools.wrappfile") == unformatted)
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - 0 when it succeeded.
  @Test func checkPassesWhenEveryFileIsFormatted() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("Wrappfile", formatted)
    let ran = try runWrappa(["fmt", "--check", "Wrappfile"], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.isEmpty)
  }

  /// @see docs/cli.md § "wrappa fmt" - a file that doesn't parse isn't formatted.
  @Test func aFileThatDoesntParseFailsAndTheRestAreFormatted() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("a.wrappfile", "STAGE a\n")
    try folder.write("b.wrappfile", unformatted)
    let ran = try runWrappa(["fmt", "."], in: folder.url)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("a.wrappfile:1:1: error: "), "\(ran.errorOutput)")
    #expect(try folder.read("a.wrappfile") == "STAGE a\n")
    #expect(try folder.read("b.wrappfile") == formatted)
  }

  @Test func aLinkedWrappfileIsWrittenThroughAndKept() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("real/source.txt", unformatted)
    try FileManager.default.createSymbolicLink(
      at: folder.url.appending(path: "Wrappfile"),
      withDestinationURL: folder.url.appending(path: "real/source.txt"))
    try FileManager.default.createDirectory(
      at: folder.url.appending(path: "sub"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: folder.url.appending(path: "sub/tools.wrappfile").path(percentEncoded: false),
      withDestinationPath: "../real/source.txt")
    let ran = try runWrappa(["fmt", "."], in: folder.url)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(try folder.read("real/source.txt") == formatted)
    for link in ["Wrappfile", "sub/tools.wrappfile"] {
      let path = folder.url.appending(path: link).path(percentEncoded: false)
      #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil)
    }
  }

  /// @see docs/cli.md § "wrappa fmt" - a path that names nothing is reported, and the rest
  /// are formatted.
  @Test func aMissingPathFailsAndTheRestAreFormatted() throws {
    let folder = Folder()
    defer { folder.remove() }
    try folder.write("good.wrappfile", unformatted)
    let ran = try runWrappa(["fmt", "nope", "good.wrappfile"], in: folder.url)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("nope"))
    #expect(try folder.read("good.wrappfile") == formatted)
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 2 when the command line is wrong.
  @Test func needsAPath() throws {
    #expect(try runWrappa(["fmt"], in: nil).status == 2)
  }
}
