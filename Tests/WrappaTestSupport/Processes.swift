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
  _ executable: String, _ arguments: [String], currentDirectory: URL? = nil
) throws -> ProgramResult {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  if let currentDirectory {
    process.currentDirectoryURL = currentDirectory
  }
  let output = Pipe()
  let errorOutput = Pipe()
  process.standardOutput = output
  process.standardError = errorOutput
  process.standardInput = FileHandle.nullDevice
  try process.run()
  // Read both pipes before waiting, so a full pipe can't block the program.
  let outputData = output.fileHandleForReading.readDataToEndOfFile()
  let errorData = errorOutput.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  return ProgramResult(
    status: process.terminationStatus,
    output: String(decoding: outputData, as: UTF8.self),
    errorOutput: String(decoding: errorData, as: UTF8.self))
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
