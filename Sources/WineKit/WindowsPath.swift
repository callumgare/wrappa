import Foundation

/// A Windows path read as its drive's letter and the folders below the drive's root, `.`
/// and `..` worked out, so it never leaves its drive: `C:\a\..\b` is `c` and `["b"]`, and
/// one whose `..` climbs above the drive's root is refused. Every Windows path the module
/// turns into a Mac path is read here first, so none leads out of the prefix, or out of
/// its drive's folder for another letter.
///
/// docs/modules/wine/drives-and-links.md § "Windows paths" - exactly
public struct WindowsPath: Sendable, Equatable {
  /// The drive's letter, lower-case.
  public var letter: String
  /// The folders and file below the drive's root, none of them `.` or `..`.
  public var segments: [String]

  /// A path from its parts, already worked out.
  public init(letter: String, segments: [String]) {
    self.letter = letter
    self.segments = segments
  }

  /// A path read, or nil when it isn't a Windows path (a letter, `:`, then `\` or `/`),
  /// `wine://` before it allowed. Throws for one that climbs above its drive's root.
  public static func read(_ text: String) throws -> WindowsPath? {
    guard isWritten(text) else { return nil }
    let written = text.lowercased().hasPrefix("wine://") ? String(text.dropFirst(7)) : text
    let characters = Array(written)
    var segments: [String] = []
    let parts = characters.dropFirst(3).split(whereSeparator: { $0 == "\\" || $0 == "/" })
    for part in parts.map({ String($0) }) {
      switch part {
      case ".": continue
      case "..":
        guard !segments.isEmpty else {
          throw WineError(
            "\(written) leads out of its drive: its .. climbs above \(characters[0]):\\, "
              + "which would reach outside the prefix")
        }
        segments.removeLast()
      default: segments.append(part)
      }
    }
    return WindowsPath(letter: characters[0].lowercased(), segments: segments)
  }

  /// Whether `text` is written as a Windows path (a letter, `:`, then `\\` or `/`),
  /// `wine://` before it allowed, whether or not it can be read.
  public static func isWritten(_ text: String) -> Bool {
    let written = text.lowercased().hasPrefix("wine://") ? String(text.dropFirst(7)) : text
    let characters = Array(written.prefix(3))
    return characters.count == 3 && characters[0].isASCII && characters[0].isLetter
      && characters[1] == ":" && (characters[2] == "\\" || characters[2] == "/")
  }

  /// The path below the drive's root, `/`-separated, empty for the root.
  public var relative: String { segments.joined(separator: "/") }
}
