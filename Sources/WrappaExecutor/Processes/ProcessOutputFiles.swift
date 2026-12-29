import Foundation

/// A started process's output files, written as its lines are read.
package final class ProcessOutputFiles: @unchecked Sendable {
  private let lock = NSLock()
  private let stdout: FileHandle
  private let stderr: FileHandle
  private let output: FileHandle
  /// Which stream each piece of `output` came from (``OutputPlaces``).
  private let places: FileHandle
  private var length: UInt64 = 0

  package init(folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func open(_ name: String) throws -> FileHandle {
      let file = folder.appending(path: name)
      FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
      return try FileHandle(forWritingTo: file)
    }
    stdout = try open("stdout")
    stderr = try open("stderr")
    output = try open("output")
    places = try open(OutputPlaces.fileName)
  }

  package func write(_ stream: OutputStream, _ line: String) {
    write(stream, piece: line + "\n")
  }

  /// A line, or a part of one a carriage return ended, with what ended it.
  func write(_ stream: OutputStream, piece: String) {
    let data = Data(piece.utf8)
    lock.withLock {
      length += UInt64(data.count)
      // Before the piece itself, so whoever has read the piece finds where it came from.
      places.write(OutputPlaces.record(stream, endingAt: length))
      (stream == .stdout ? stdout : stderr).write(data)
      output.write(data)
    }
  }

  deinit {
    try? stdout.close()
    try? stderr.close()
    try? output.close()
    try? places.close()
  }
}
