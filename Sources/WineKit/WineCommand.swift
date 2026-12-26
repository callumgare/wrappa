import Foundation

/// A `RUN`'s or `START`'s command read Wine's way: the program it runs and its arguments
/// (docs/modules/wine/running-programs.md § "Running programs").
public struct WineCommand: Sendable, Equatable {
  /// The program run: `wine` or `wineserver` in the app's Wine.
  public var program: URL
  /// Its arguments.
  public var arguments: [String]

  /// A command from its program and arguments.
  public init(program: URL, arguments: [String]) {
    self.program = program
    self.arguments = arguments
  }

  /// Whether a command is Wine's, which the runner claims: one starting `wine`, `wine64`
  /// when the version ships it, `wineserver`, a Windows path, or the tree's `wine` by its
  /// path.
  public static func claims(_ command: String, in installation: WineInstallation) -> Bool {
    guard let first = words(command).first else { return false }
    return kind(of: first, in: installation) != nil
  }

  enum Kind { case wine, wineserver, windowsPath }

  /// What a command's first word runs, or nil when it isn't Wine's.
  static func kind(of word: String, in installation: WineInstallation) -> Kind? {
    if word == "wine" { return .wine }
    if word == "wine64" {
      return FileManager.default.fileExists(atPath: installation.wine64.path(percentEncoded: false))
        ? .wine : nil
    }
    if word == "wineserver" { return .wineserver }
    if isWindowsPath(word) { return .windowsPath }
    // The tree's `wine` by its path, relative to the tree or in full.
    let relative = "SharedSupport/wine/bin/"
    let full = installation.wine.appending(path: "bin").path(percentEncoded: false)
    for folder in [relative, full.hasSuffix("/") ? full : full + "/"] where word.hasPrefix(folder) {
      switch String(word.dropFirst(folder.count)) {
      case "wine", "wine64": return .wine
      case "wineserver": return .wineserver
      default: return nil
      }
    }
    return nil
  }

  /// Whether a word is a Windows path: a drive letter, `:` and `\`.
  public static func isWindowsPath(_ word: String) -> Bool {
    let characters = Array(word)
    return characters.count >= 3 && characters[0].isASCII && characters[0].isLetter
      && characters[1] == ":" && characters[2] == "\\"
  }

  /// Refuses a command of several lines, which Wine would be given as one program's
  /// arguments: no shell reads it (docs/modules/wine/running-programs.md § "Running programs").
  public static func requireOneCommand(_ command: String) throws {
    var quote: Character?
    for character in command.trimmingCharacters(in: .whitespacesAndNewlines) {
      if let open = quote {
        if character == open { quote = nil }
      } else if character == "'" || character == "\"" {
        quote = character
      } else if character.isNewline {
        let first = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? command
        throw WineError(
          "\(first.trimmingCharacters(in: .whitespaces)) has more commands on the lines below "
            + "it, and Wine runs one program at a time, with no shell: give each a RUN of its own")
      }
    }
  }

  /// Reads a command: its words, then what runs.
  public static func read(_ command: String, in installation: WineInstallation) throws
    -> WineCommand
  {
    try requireOneCommand(command)
    var words = words(command)
    guard let first = words.first, let kind = kind(of: first, in: installation) else {
      throw WineError("\(command.trimmingCharacters(in: .whitespaces)) isn't a command of Wine's")
    }
    switch kind {
    case .wineserver:
      return WineCommand(program: installation.wineserver, arguments: Array(words.dropFirst()))
    case .wine:
      words.removeFirst()
    case .windowsPath:
      break
    }
    guard let program = words.first else {
      throw WineError("\(first) has no program to run: it's \(first) <program> [arguments]")
    }
    if isWindowsPath(program) {
      return WineCommand(
        program: installation.wineProgram,
        arguments: [
          "start", "/wait", "/unix", try macPath(of: program, in: installation.prefix),
        ]
          + words.dropFirst())
    }
    return WineCommand(program: installation.wineProgram, arguments: words)
  }

  /// A Windows path's Mac path through the prefix's `dosdevices`:
  /// `C:\setup\setup.exe` is `<prefix>/dosdevices/c:/setup/setup.exe`. One that isn't a
  /// Windows path, or climbs above its drive's root, is refused (`WindowsPath`).
  public static func macPath(of windowsPath: String, in prefix: URL) throws -> String {
    guard let read = try WindowsPath.read(windowsPath) else {
      throw WineError("\(windowsPath) isn't a Windows path")
    }
    var path = WineEnvironment.path(prefix) + "/dosdevices/\(read.letter):"
    for part in read.segments { path += "/" + part }
    return path
  }

  /// Removes a path on `C:`, a file or a folder, from the prefix itself (`drive_c`):
  /// refused when any part of it, the last included, is a symbolic link, as removing
  /// through one would reach outside the prefix, or remove a link a session placed.
  /// Whether there was anything to remove.
  ///
  /// docs/modules/wine/running-programs.md § "Running programs" - `--clear=<path>[;<path>…]`
  @discardableResult
  public static func clear(_ windowsPath: String, in prefix: URL) throws -> Bool {
    guard let read = try WindowsPath.read(windowsPath), read.letter == "c",
      !read.segments.isEmpty
    else {
      throw WineError("\(windowsPath) isn't a path on C: to clear")
    }
    var path = WineEnvironment.path(prefix) + "/drive_c"
    for part in [""] + read.segments {
      if !part.isEmpty { path += "/" + part }
      var status = stat()
      guard lstat(path, &status) == 0 else { return false }
      if status.st_mode & S_IFMT == S_IFLNK {
        throw WineError(
          "\(windowsPath) passes through a link (\(path)), so it isn't cleared: --clear removes "
            + "only what's in the attached image itself")
      }
    }
    try FileManager.default.removeItem(atPath: path)
    return true
  }

  /// A command's words: split at spaces and tabs, `'…'` and `"…"` quoting with nothing
  /// escaped inside, a quoted part joining the rest of its word, and `\` an ordinary
  /// character everywhere.
  public static func words(_ command: String) -> [String] {
    var words: [String] = []
    var word = ""
    var inWord = false
    var quote: Character?
    for character in command {
      if let open = quote {
        if character == open { quote = nil } else { word.append(character) }
        continue
      }
      switch character {
      case " ", "\t", "\n":
        if inWord { words.append(word) }
        word = ""
        inWord = false
      case "'", "\"":
        quote = character
        inWord = true
      default:
        word.append(character)
        inWord = true
      }
    }
    if inWord { words.append(word) }
    return words
  }
}
