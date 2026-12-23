import Foundation
import Wrappa

// The Language Server Protocol's base protocol: JSON-RPC messages, each after a
// `Content-Length` header (docs/internals/language-tools.md § "Highlighting").

/// Reads framed messages from bytes as they come.
struct MessageReader {
  private var buffer: [UInt8] = []

  /// What a frame held: a message, or text that isn't JSON.
  enum Frame: Equatable {
    case message(JSONValue)
    case malformed
  }

  /// Takes in bytes; returns each whole frame they complete.
  mutating func take(_ bytes: some Sequence<UInt8>) -> [Frame] {
    buffer.append(contentsOf: bytes)
    var frames: [Frame] = []
    while let frame = next() { frames.append(frame) }
    return frames
  }

  private static let headerEnd: [UInt8] = Array("\r\n\r\n".utf8)

  /// The frame whose header is read, waiting for its body: where the body starts, and
  /// its length.
  private var waiting: (start: Int, length: Int)?

  private mutating func next() -> Frame? {
    if waiting == nil {
      guard let end = Self.find(Self.headerEnd, in: buffer) else { return nil }
      let header = String(decoding: buffer[..<end], as: UTF8.self)
      let length = header.split(separator: "\r\n").lazy.compactMap { line -> Int? in
        let parts = line.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
        return Int(parts[1].trimmingCharacters(in: .whitespaces))
      }.first
      guard let length, length >= 0 else {
        buffer.removeFirst(end + Self.headerEnd.count)
        return .malformed
      }
      waiting = (end + Self.headerEnd.count, length)
    }
    guard let (start, length) = waiting, buffer.count >= start + length else { return nil }
    let body = String(decoding: buffer[start..<start + length], as: UTF8.self)
    buffer.removeFirst(start + length)
    waiting = nil
    guard let message = try? JSONValue(json: body), message.objectValue != nil else {
      return .malformed
    }
    return .message(message)
  }

  private static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
    guard haystack.count >= needle.count else { return nil }
    for index in 0...(haystack.count - needle.count)
    where haystack[index..<index + needle.count].elementsEqual(needle) {
      return index
    }
    return nil
  }
}

/// A message as it's written: its header, then its JSON.
func framed(_ message: JSONValue) -> Data {
  let body = Data(message.jsonText.utf8)
  return Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
}
