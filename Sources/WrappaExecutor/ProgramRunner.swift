import Foundation

/// Which of a program's outputs a line came from.
package enum OutputStream: String, Sendable {
  case stdout, stderr
}

/// Runs a program to its end, handing on each line it writes as it writes it.
package enum ProgramRunner {
  /// Runs `executable`, in `sandbox` if given, starting in `workingDirectory`, with
  /// exactly `environment`. Returns its exit status, or 128 plus the signal that ended it.
  package static func run(
    _ executable: String, arguments: [String], environment: [String: String],
    workingDirectory: URL, sandbox: SandboxProfile?, temporaryFolder: URL,
    onOutput: @escaping @Sendable (OutputStream, String) -> Void
  ) async throws -> Int32 {
    let process = Process()
    if let sandbox {
      let profileFile = temporaryFolder.appending(path: ".wrappa-sandbox.sb")
      try sandbox.text.write(to: profileFile, atomically: true, encoding: .utf8)
      process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
      process.arguments = ["-f", profileFile.path(percentEncoded: false), executable] + arguments
    } else {
      process.executableURL = URL(fileURLWithPath: executable)
      process.arguments = arguments
    }
    process.environment = environment
    process.currentDirectoryURL = workingDirectory
    process.standardInput = FileHandle.nullDevice
    // Pipes, not files: a program checks the file its output goes to against the
    // sandbox before writing (docs/implementation-notes.md § "A step's sandbox profile").
    let output = Pipe()
    let errorOutput = Pipe()
    process.standardOutput = output
    process.standardError = errorOutput

    return try await withCheckedThrowingContinuation { continuation in
      let readers = DispatchGroup()
      for (pipe, stream) in [(output, OutputStream.stdout), (errorOutput, .stderr)] {
        readers.enter()
        Thread.detachNewThread {
          LineReader.read(pipe.fileHandleForReading) { onOutput(stream, $0) }
          readers.leave()
        }
      }
      process.terminationHandler = { process in
        readers.notify(queue: .global()) {
          let status =
            process.terminationReason == .uncaughtSignal
            ? 128 + process.terminationStatus : process.terminationStatus
          continuation.resume(returning: status)
        }
      }
      do {
        try process.run()
      } catch {
        try? output.fileHandleForWriting.close()
        try? errorOutput.fileHandleForWriting.close()
        process.terminationHandler = nil
        continuation.resume(throwing: error)
      }
    }
  }
}

/// Reads a file handle to its end, a line at a time.
enum LineReader {
  static func read(_ handle: FileHandle, _ line: (String) -> Void) {
    var pending = Data()
    while true {
      let chunk = handle.availableData
      if chunk.isEmpty { break }
      pending.append(chunk)
      while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
        line(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
        pending.removeSubrange(pending.startIndex...newline)
      }
    }
    if !pending.isEmpty {
      line(String(decoding: pending, as: UTF8.self))
    }
  }
}
