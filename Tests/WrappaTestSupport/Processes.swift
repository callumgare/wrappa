import Foundation

/// What a finished program printed and returned.
public struct ProgramResult: Sendable {
  public var status: Int32
  public var output: String
  public var errorOutput: String
}

/// Runs a program to its end, reading its output.
///
/// For tests only: it may run developer tools (`otool`, `swift`), which wrappa itself
/// never may (docs/goals-and-principles.md).
public func runProgram(
  _ executable: String, _ arguments: [String], currentDirectory: URL? = nil,
  environment: [String: String]? = nil
) throws -> ProgramResult {
  // Output goes to files rather than pipes, so a full pipe can never block the program.
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-run-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let outputFile = folder.appending(path: "out")
  let errorFile = folder.appending(path: "err")
  FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
  FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  if let currentDirectory {
    process.currentDirectoryURL = currentDirectory
  }
  if let environment {
    process.environment = environment
  }
  process.standardOutput = try FileHandle(forWritingTo: outputFile)
  process.standardError = try FileHandle(forWritingTo: errorFile)
  process.standardInput = FileHandle.nullDevice
  try process.run()
  process.waitUntilExit()
  return ProgramResult(
    status: process.terminationStatus,
    output: String(decoding: try Data(contentsOf: outputFile), as: UTF8.self),
    errorOutput: String(decoding: try Data(contentsOf: errorFile), as: UTF8.self))
}

/// The libraries a binary links, as `otool -L` lists them, for checking that a binary
/// wrappa puts in an app links only macOS's own (`/System`, `/usr/lib`).
public func linkedLibraries(of binary: URL) throws -> [String] {
  let result = try runProgram("/usr/bin/otool", ["-L", binary.path(percentEncoded: false)])
  guard result.status == 0 else {
    throw ProgramFailed(program: "otool", status: result.status, errorOutput: result.errorOutput)
  }
  // A universal binary lists each architecture's libraries under a line naming it.
  var libraries: [String] = []
  for line in result.output.split(separator: "\n") where line.hasPrefix("\t") {
    let path =
      line.trimmingCharacters(in: .whitespaces)
      .components(separatedBy: " (compatibility").first ?? ""
    if !path.isEmpty && !libraries.contains(path) {
      libraries.append(path)
    }
  }
  return libraries
}

/// A program that exited unsuccessfully.
public struct ProgramFailed: Error, CustomStringConvertible {
  public var program: String
  public var status: Int32
  public var errorOutput: String

  public var description: String { "\(program) exited \(status): \(errorOutput)" }
}
