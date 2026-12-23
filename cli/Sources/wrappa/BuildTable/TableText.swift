import Foundation
import Wrappa

/// How many terminal columns text takes: an East Asian wide character or an emoji two, a
/// combining mark none, anything else one. A small `wcwidth`, so the table cuts a row and
/// places a value by what a terminal shows (docs/cli/build.md § "The table's layout").
enum DisplayWidth {
  /// Wide and fullwidth blocks (East Asian Width W and F), from Markus Kuhn's `wcwidth`.
  private static let wide: [ClosedRange<UInt32>] = [
    0x1100...0x115F, 0x231A...0x231B, 0x2329...0x232A, 0x23E9...0x23EC, 0x23F0...0x23F0,
    0x23F3...0x23F3, 0x25FD...0x25FE, 0x2614...0x2615, 0x2E80...0x303E, 0x3041...0x33FF,
    0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3,
    0xF900...0xFAFF, 0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6,
    0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x2FFFD, 0x30000...0x3FFFD,
  ]

  static func of(_ scalar: Unicode.Scalar) -> Int {
    let value = scalar.value
    if value < 0x20 || (0x7F..<0xA0).contains(value) { return 0 }
    switch scalar.properties.generalCategory {
    case .nonspacingMark, .enclosingMark, .format: return 0
    default: break
    }
    if scalar.properties.isEmojiPresentation { return 2 }
    return wide.contains { $0.contains(value) } ? 2 : 1
  }

  /// A character's columns: an emoji sequence or a wide character with marks on it is two,
  /// whatever it's made of.
  static func of(_ character: Character) -> Int {
    let scalars = character.unicodeScalars
    if scalars.count > 1, scalars.contains(where: { $0.value == 0xFE0F }),
      scalars.first?.properties.isEmoji == true
    {
      return 2
    }
    return min(2, scalars.reduce(0) { $0 + of($1) })
  }

  static func of(_ text: some StringProtocol) -> Int {
    text.reduce(0) { $0 + of($1) }
  }
}

/// The table's text: values as JSON, times, sizes, paths, checksums and output cleaned
/// (docs/cli/build.md § "Progress").
enum TableText {
  /// A value as the table shows it: JSON, with a space after each `,` and `:`, an object's
  /// keys in `order` first, then sorted (docs/cli/build.md § "Values and labels").
  static func json(_ value: JSONValue, order: [String] = []) -> String {
    switch value {
    case .null: return "null"
    case .bool(let bool): return bool ? "true" : "false"
    case .number(let number): return self.number(number)
    case .string(let string): return quoted(string)
    case .array(let array): return "[" + array.map { json($0) }.joined(separator: ", ") + "]"
    case .object(let object):
      return "{"
        + keys(of: object, order: order).map { "\(quoted($0)): \(json(object[$0] ?? .null))" }
        .joined(separator: ", ") + "}"
    }
  }

  /// An object's keys: those in `order` it has, then the rest sorted.
  static func keys(of object: [String: JSONValue], order: [String]) -> [String] {
    let first = order.filter { object[$0] != nil }
    return first + object.keys.filter { !first.contains($0) }.sorted()
  }

  /// A value put in place of its `${…}`, as compact does: text as it is, anything else as
  /// JSON (docs/cli/build.md § "Detail levels").
  static func inline(_ value: JSONValue) -> String {
    value.stringValue ?? json(value)
  }

  static func number(_ number: Double) -> String {
    if number.rounded() == number, abs(number) < 1e15 { return String(Int64(number)) }
    return String(number)
  }

  /// Text as a JSON string.
  static func quoted(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      case "\n": result += "\\n"
      case "\t": result += "\\t"
      case "\r": result += "\\r"
      default:
        if scalar.value < 0x20 {
          result += String(format: "\\u%04x", scalar.value)
        } else {
          result.unicodeScalars.append(scalar)
        }
      }
    }
    return result + "\""
  }

  /// A time: one decimal under a minute (`0.0s` to `59.9s`), then minutes and seconds
  /// (`1m 2s`), and from an hour, hours and minutes (`1h 2m`)
  /// (docs/cli/build.md § "The status column").
  static func time(_ seconds: Double) -> String {
    // A time from a file replayed may be anything: none is under 0 or over a year.
    let seconds = seconds.isFinite ? min(max(seconds, 0), 366 * 24 * 3600) : 0
    let tenths = (seconds * 10).rounded()
    if tenths < 600 { return String(format: "%.1fs", tenths / 10) }
    let whole = Int(seconds.rounded())
    if whole < 3600 { return "\(whole / 60)m \(whole % 60)s" }
    let minutes = whole / 60
    return "\(minutes / 60)h \(minutes % 60)m"
  }

  /// A size, in decimal units with one decimal: `25.9 MB`, `1.2 GB`.
  static func bytes(_ count: Double) -> String {
    let count = count.isFinite ? count : 0
    let units = ["kB", "MB", "GB", "TB"]
    guard count >= 1000 else { return "\(Int(max(count, 0))) B" }
    var value = count / 1000
    var unit = 0
    while value >= 999.95, unit < units.count - 1 {
      value /= 1000
      unit += 1
    }
    return String(format: "%.1f %@", value, units[unit])
  }

  /// A path as the table shows it: `~/` for the home folder, and quoted after it when it
  /// has a space or anything else a shell reads, so it pastes into one
  /// (docs/cli/build.md § "The header and the footer").
  static func path(_ path: String, home: String?) -> String {
    if let home, !home.isEmpty {
      let home = home.hasSuffix("/") ? String(home.dropLast()) : home
      if path == home { return "~" }
      if path.hasPrefix(home + "/") {
        return "~/" + shellQuoted(String(path.dropFirst(home.count + 1)))
      }
    }
    return shellQuoted(path)
  }

  /// Text a shell reads as one word: as it is when it's plain, else in double quotes.
  static func shellQuoted(_ text: String) -> String {
    let special = Set(" \t\n\"'\\$`!*?[](){};&|<>#")
    guard !text.isEmpty, text.contains(where: { special.contains($0) }) || text.hasPrefix("~")
    else { return text }
    var result = "\""
    for character in text {
      if "\"\\$`".contains(character) { result.append("\\") }
      result.append(character)
    }
    return result + "\""
  }

  /// A failure's message as a cap says it, starting with a capital letter
  /// (docs/cli/build.md § "A step's output").
  static func capitalised(_ text: String) -> String {
    guard let first = text.first else { return text }
    return first.uppercased() + text.dropFirst()
  }

  /// Where each checksum in `characters` is shortened: the digits between its first 8 and
  /// its last 4. A checksum is `<kind>:<hex>`, 32 or more hexadecimal digits, with no letter
  /// or digit on either side (docs/cli/build.md § "Checksums in the table").
  static func checksumMiddles(_ characters: [Character]) -> [Range<Int>] {
    func word(_ character: Character) -> Bool {
      character.isASCII && (character.isLetter || character.isNumber)
    }
    var middles: [Range<Int>] = []
    var index = 0
    while index < characters.count {
      defer { index += 1 }
      guard characters[index] == ":" else { continue }
      var start = index
      while start > 0, word(characters[start - 1]) || characters[start - 1] == "-" { start -= 1 }
      while start < index, characters[start] == "-" { start += 1 }
      guard start < index, characters[start].isASCII, characters[start].isLetter else { continue }
      var end = index + 1
      while end < characters.count, characters[end].isHexDigit, characters[end].isASCII { end += 1 }
      guard end - index - 1 >= 32, end == characters.count || !word(characters[end]) else {
        continue
      }
      middles.append((index + 1 + 8)..<(end - 4))
      index = end - 1
    }
    return middles
  }

  /// Text with its checksums shortened, as compact shows them.
  static func shortened(_ text: String, ellipsis: String = "…") -> String {
    var characters = Array(text)
    for middle in checksumMiddles(characters).reversed() {
      characters.replaceSubrange(middle, with: Array(ellipsis))
    }
    return String(characters)
  }

  /// A line of a step's output as it's drawn: its escape sequences removed, a line rewritten
  /// with `\r` as its last part, tabs expanded, and nothing else that moves the cursor
  /// (docs/cli/build.md § "A step's output").
  static func cleaned(_ line: String) -> String {
    var text = withoutEscapes(line)
    if text.contains("\r") {
      text =
        text.split(separator: "\r", omittingEmptySubsequences: true).last.map(String.init) ?? ""
    }
    text = String(
      String.UnicodeScalarView(
        text.unicodeScalars.filter { scalar in
          scalar == "\t" || !(scalar.value < 0x20 || (0x7F..<0xA0).contains(scalar.value))
        }))
    return expandingTabs(text)
  }

  /// Bytes a step wrote as a line, cleaned: those that aren't UTF-8 are U+FFFD (`�`).
  static func cleaned(bytes: some Collection<UInt8>) -> String {
    cleaned(String(decoding: Array(bytes), as: UTF8.self))
  }

  private static func withoutEscapes(_ line: String) -> String {
    guard line.unicodeScalars.contains("\u{1B}") || line.unicodeScalars.contains("\u{9B}") else {
      return line
    }
    var result = String.UnicodeScalarView()
    let scalars = Array(line.unicodeScalars)
    var index = 0
    while index < scalars.count {
      let scalar = scalars[index]
      if scalar == "\u{9B}" {  // a CSI in one byte
        index = afterControlSequence(scalars, from: index + 1)
      } else if scalar != "\u{1B}" {
        result.append(scalar)
        index += 1
      } else if index + 1 >= scalars.count {
        index += 1
      } else {
        switch scalars[index + 1] {
        case "[": index = afterControlSequence(scalars, from: index + 2)
        case "]", "P", "X", "^", "_": index = afterString(scalars, from: index + 2)
        default: index = afterEscape(scalars, from: index + 1)
        }
      }
    }
    return String(result)
  }

  /// After `ESC [`: parameters and intermediates, then a final byte.
  private static func afterControlSequence(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
    var index = start
    while index < scalars.count {
      let value = scalars[index].value
      index += 1
      if (0x40...0x7E).contains(value) { break }
    }
    return index
  }

  /// After any other escape: its intermediates (0x20–0x2F), then one final byte
  /// (0x30–0x7E), as `ESC ( B` (`tput sgr0`'s) has.
  private static func afterEscape(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
    var index = start
    while index < scalars.count, (0x20...0x2F).contains(scalars[index].value) { index += 1 }
    if index < scalars.count, (0x30...0x7E).contains(scalars[index].value) { index += 1 }
    return index
  }

  /// A statement's words, split at spaces outside quotes, its quotes kept:
  /// `START "./my server.sh" AS server` is 4.
  static func words(_ text: String) -> [String] {
    var words: [String] = []
    var word = ""
    var quote: Character?
    var escaped = false
    for character in text {
      if escaped {
        word.append(character)
        escaped = false
      } else if character == "\\", quote != "'" {
        word.append(character)
        escaped = true
      } else if let open = quote {
        word.append(character)
        if character == open { quote = nil }
      } else if character == "\"" || character == "'" {
        word.append(character)
        quote = character
      } else if character == " " {
        if !word.isEmpty { words.append(word) }
        word = ""
      } else {
        word.append(character)
      }
    }
    if !word.isEmpty { words.append(word) }
    return words
  }

  /// After `ESC ]` and the like: up to a BEL or a string terminator (`ESC \`).
  private static func afterString(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
    var index = start
    while index < scalars.count {
      if scalars[index] == "\u{7}" || scalars[index] == "\u{9C}" { return index + 1 }
      if scalars[index] == "\u{1B}" { return min(index + 2, scalars.count) }
      index += 1
    }
    return index
  }

  /// Tabs as spaces, to the next multiple of 8 columns.
  static func expandingTabs(_ text: String) -> String {
    guard text.contains("\t") else { return text }
    var result = ""
    var column = 0
    for character in text {
      if character == "\t" {
        let spaces = 8 - column % 8
        result += String(repeating: " ", count: spaces)
        column += spaces
      } else {
        result.append(character)
        column += DisplayWidth.of(character)
      }
    }
    return result
  }
}
