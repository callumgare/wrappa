import Foundation

/// How a program is run at launch: the wine module's runner's launch options, as values, so
/// a caller's own launcher gives the same ones in code that a `.wap` file gives on a `RUN`.
///
/// Two are built, ``clear`` and ``cleanExit``. ``displayMode`` is checked, and refused when
/// a program is run with it, as `WineKit` doesn't carry the Windows program that sets it.
/// The rest arm in-process helpers, code loaded into the program's own process, which
/// `WineKit` doesn't have: they're read and checked, and do nothing (``inert``).
///
/// ```swift
/// var options = try WineLaunchOptions(options: ["clear": #"C:\Game\wmLaunch.tmp"#])
/// options.cleanExit = .init(log: #"C:\Game\game.log"#, line: "Shutdown complete")
/// try options.check()
/// ```
///
/// docs/modules/wine/running-programs.md § "Running programs" - the launch options, exactly
public struct WineLaunchOptions: Sendable, Equatable {
  /// What the program draws with (`--graphics`).
  public enum Graphics: String, Sendable, CaseIterable {
    case directDraw = "direct-draw"
    case direct3D = "direct-3d"
  }

  /// Whether native fullscreen is armed (`--window`).
  public enum Window: String, Sendable, CaseIterable {
    case fullscreen, windowed
  }

  /// What cnc-ddraw does with the mouse (`--mouse`).
  public enum Mouse: String, Sendable, CaseIterable {
    case grabEarly = "grab-early"
    case free
  }

  /// The screen a program sees (`--display-mode`): each size 320 to 8192, and the depth,
  /// if given, 8, 16 or 32.
  public struct DisplayMode: Sendable, Equatable {
    /// Its width, in pixels.
    public var width: Int
    /// Its height, in pixels.
    public var height: Int
    /// Its colour depth, in bits; nil leaves the depth as it is.
    public var depth: Int?

    /// A mode checked as ``init(parsing:)`` checks one.
    public init(width: Int, height: Int, depth: Int? = nil) throws {
      guard (320...8192).contains(width), (320...8192).contains(height),
        depth.map({ [8, 16, 32].contains($0) }) ?? true
      else {
        throw Self.invalid(
          "\(width)x\(height)" + (depth.map { "x\($0)" } ?? ""))
      }
      self.width = width
      self.height = height
      self.depth = depth
    }

    /// `<width>x<height>[x<depth>]`, as the option is written.
    public init(parsing text: String) throws {
      let parts = text.split(separator: "x", omittingEmptySubsequences: false).map { Int($0) }
      guard parts.count == 2 || parts.count == 3, let width = parts[0], let height = parts[1],
        parts.count == 2 || parts[2] != nil
      else { throw Self.invalid(text) }
      do {
        try self.init(width: width, height: height, depth: parts.count == 3 ? parts[2] : nil)
      } catch {
        throw Self.invalid(text)
      }
    }

    static func invalid(_ text: String) -> WineError {
      WineError(
        "--display-mode=\(text) isn't a display mode: it's <width>x<height>[x<depth>], each "
          + "size 320 to 8192 and the depth 8, 16 or 32")
    }

    /// As the option is written.
    public var text: String { "\(width)x\(height)" + (depth.map { "x\($0)" } ?? "") }
  }

  /// A log line that says the program quit, rather than crashed (`--clean-exit-log` and
  /// `--clean-exit-line`).
  public struct CleanExit: Sendable, Equatable {
    /// The log's Windows path, resolved against the prefix when it's read.
    public var log: String
    /// The text a line of it holds when the program quit cleanly.
    public var line: String

    /// The log's Windows path, and the text a clean quit's line holds.
    public init(log: String, line: String) {
      self.log = log
      self.line = line
    }

    /// Whether a program that started at `started` has quit cleanly: its log, resolved
    /// against `prefix`, was written since then and has a line holding ``line``.
    public func says(started: Date, prefix: URL) -> Bool {
      guard let path = try? WineCommand.macPath(of: log, in: prefix),
        let attributes = try? FileManager.default.attributesOfItem(atPath: path),
        let modified = attributes[.modificationDate] as? Date, modified >= started,
        let data = FileManager.default.contents(atPath: path)
      else { return false }
      let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
      return text.split(whereSeparator: \.isNewline).contains { $0.contains(line) }
    }
  }

  /// What the program draws with (`--graphics`); inert.
  public var graphics: Graphics?
  /// Whether native fullscreen is armed (`--window`); inert.
  public var window: Window?
  /// The screen the program sees (`--display-mode`); refused when a program is run.
  public var displayMode: DisplayMode?
  /// What cnc-ddraw does with the mouse (`--mouse`); inert.
  public var mouse: Mouse?
  /// Keys the app's Quit would press in the game's window (`--quit-key`).
  public var quitKey: String?
  /// Keys a second Quit within 10 seconds would press (`--quit-confirm-key`).
  public var quitConfirmKey: String?
  /// The log line that says the program quit, rather than crashed (`--clean-exit-log`,
  /// `--clean-exit-line`).
  public var cleanExit: CleanExit?
  /// Where the game keeps its own fullscreen setting, `<file>:<key>`
  /// (`--fullscreen-setting`).
  public var fullscreenSetting: String?
  /// Windows paths on `C:` removed before the program starts (`--clear`).
  public var clear: [String]

  /// Options from their values, unchecked (``check()``); none by default.
  public init(
    graphics: Graphics? = nil, window: Window? = nil, displayMode: DisplayMode? = nil,
    mouse: Mouse? = nil, quitKey: String? = nil, quitConfirmKey: String? = nil,
    cleanExit: CleanExit? = nil, fullscreenSetting: String? = nil, clear: [String] = []
  ) {
    self.graphics = graphics
    self.window = window
    self.displayMode = displayMode
    self.mouse = mouse
    self.quitKey = quitKey
    self.quitConfirmKey = quitConfirmKey
    self.cleanExit = cleanExit
    self.fullscreenSetting = fullscreenSetting
    self.clear = clear
  }

  /// The options' names, as a `RUN` gives them (without `--`).
  public static let names: Set<String> = [
    "graphics", "window", "display-mode", "mouse", "quit-key", "quit-confirm-key",
    "clean-exit-log", "clean-exit-line", "fullscreen-setting", "clear",
  ]

  /// Those that arm in-process helpers, which `WineKit` doesn't have, in the order a
  /// warning names them.
  public static let helperNames: [String] = [
    "window", "mouse", "quit-key", "quit-confirm-key", "fullscreen-setting",
  ]

  /// Options read from their text, by name without `--` (`["clear": "C:\\x.tmp"]`), each
  /// checked as the runner checks it; a name that isn't one of ``names`` is refused, and
  /// so is what ``check()`` refuses.
  public init(options: [String: String]) throws {
    self.init()
    for name in options.keys.sorted() where !Self.names.contains(name) {
      throw WineError(
        "the wine module's runner takes no --\(name) at launch: it takes "
          + Self.names.sorted().map { "--\($0)" }.joined(separator: ", "))
    }
    graphics = try Self.choice(options, "graphics", Graphics.self)
    window = try Self.choice(options, "window", Window.self)
    mouse = try Self.choice(options, "mouse", Mouse.self)
    displayMode = try options["display-mode"].map(DisplayMode.init(parsing:))
    quitKey = options["quit-key"]
    quitConfirmKey = options["quit-confirm-key"]
    fullscreenSetting = options["fullscreen-setting"]
    switch (options["clean-exit-log"], options["clean-exit-line"]) {
    case (let log?, let line?): cleanExit = CleanExit(log: log, line: line)
    case (nil, nil): break
    default: throw Self.cleanExitAlone
    }
    clear = try options["clear"].map(Self.clearedPaths) ?? []
    try check()
  }

  /// Refuses what can't be given together, and a ``clear`` path that isn't one to clear.
  public func check() throws {
    if quitConfirmKey != nil, quitKey == nil {
      throw WineError("--quit-confirm-key is given only beside --quit-key, which it confirms")
    }
    for path in clear { _ = try Self.clearedPaths(path) }
  }

  /// The options given that do nothing, as they arm an in-process helper, by name: what a
  /// plan warns of.
  public var inert: [String] {
    let given: [String: Bool] = [
      "window": window != nil, "mouse": mouse != nil, "quit-key": quitKey != nil,
      "quit-confirm-key": quitConfirmKey != nil, "fullscreen-setting": fullscreenSetting != nil,
    ]
    return Self.helperNames.filter { given[$0] == true }
  }

  static let cleanExitAlone = WineError(
    "--clean-exit-log and --clean-exit-line are given together: the log, and the line in it "
      + "that says the program quit cleanly")

  static func choice<Choice: RawRepresentable & CaseIterable>(
    _ options: [String: String], _ name: String, _: Choice.Type
  ) throws -> Choice? where Choice.RawValue == String {
    guard let value = options[name] else { return nil }
    guard let choice = Choice(rawValue: value) else {
      throw WineError(
        "--\(name)=\(value) isn't one of "
          + Choice.allCases.map { "--\(name)=\($0.rawValue)" }.joined(separator: ", "))
    }
    return choice
  }

  /// `--clear`'s paths, split at `;`: each a Windows path on `C:`, not `C:\` itself, with
  /// no `.` or `..` part; anything else is refused, naming it.
  public static func clearedPaths(_ text: String) throws -> [String] {
    try text.split(separator: ";", omittingEmptySubsequences: true).map { part in
      let path = String(part)
      let segments = path.dropFirst(3).split(whereSeparator: { $0 == "\\" || $0 == "/" })
      let onC = path.count > 3 && path.prefix(3).lowercased() == "c:\\"
      guard onC, !segments.isEmpty, !segments.contains(where: { $0 == "." || $0 == ".." })
      else {
        throw WineError(
          "--clear's \(path) isn't a path to clear: each is a Windows path on C: (not C:\\ "
            + "itself), with no . or .. part, the paths split at ;")
      }
      return path
    }
  }
}
