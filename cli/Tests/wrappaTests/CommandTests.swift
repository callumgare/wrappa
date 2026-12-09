import Foundation
import Testing

/// The built `wrappa`, in this package's debug products (`.build/debug`, a link to
/// where the build system puts them).
private func wrappaBinary() throws -> URL {
  let binary = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // wrappaTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // cli
    .appending(path: ".build/debug/wrappa")
  try #require(FileManager.default.isExecutableFile(atPath: binary.path(percentEncoded: false)))
  return binary
}

private struct Ran {
  var status: Int32
  var errorOutput: String
}

private func wrappa(_ arguments: String...) throws -> Ran {
  try wrappa(arguments)
}

private func wrappa(_ arguments: [String]) throws -> Ran {
  let process = Process()
  process.executableURL = try wrappaBinary()
  process.arguments = arguments
  let errorOutput = Pipe()
  process.standardOutput = FileHandle.nullDevice
  process.standardError = errorOutput
  try process.run()
  let data = errorOutput.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  return Ran(status: process.terminationStatus, errorOutput: String(decoding: data, as: UTF8.self))
}

/// Every command in docs/cli.md exists, and isn't written yet.
@Suite struct CommandTests {
  static let commands: [[String]] = [
    ["lint", "Wrappfile"], ["plan", "Wrappfile"], ["build", "Wrappfile"], ["fmt"],
    ["store", "list"], ["store", "remove", "key", "--shared"], ["clean", "layers"],
    ["hash", "."], ["module", "wine", "audit", "--format", "json"],
  ]

  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 1 for a command that failed.
  @Test(arguments: commands)
  func eachCommandSaysItIsNotImplemented(arguments: [String]) throws {
    let ran = try wrappa(arguments)
    #expect(ran.status == 1)
    #expect(ran.errorOutput == "error: not implemented\n")
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 2 when the command line is wrong.
  @Test func anUnknownCommandExits2() throws {
    #expect(try wrappa("frobnicate").status == 2)
    #expect(try wrappa("clean", "everything").status == 2)
    #expect(try wrappa("store", "list", "--bogus").status == 2)
  }

  @Test func helpSucceeds() throws {
    #expect(try wrappa("--help").status == 0)
  }
}
