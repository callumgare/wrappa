import Darwin
import Foundation

/// Running programs in an open session, as a caller's own launcher does: each with Wine's
/// whole environment for the attached image and the caller's own variables and plugins
/// over it, its output streamed as it runs, Windows processes found by their exe's name,
/// and Wine shut down naming the leftovers that never end by themselves.
///
/// ```swift
/// let programs = WinePrograms(
///   session: session, gstreamer: gstreamerStore, variables: ["SteamAppId": "1234"],
///   plugins: [helpers.appending(path: "quit_watch.dylib")])
/// try await programs.startDesktop()
/// let game = try await programs.start(#"C:\Game\game.exe -windowed"#, options: options)
/// for await line in game.output { log(line) }
/// let status = await game.wait()
/// try await programs.shutDown(leftovers: ["gameoverlayui.exe"])
/// ```
///
/// The wine module runs its own `RUN`s through the step, so the launch finds them as the
/// step's, but works out their environment and their server here.
///
/// docs/modules/wine.md § "A caller's own launcher"
public struct WinePrograms: Sendable {
  /// The session the programs run in, open.
  public var session: WineLaunchSession
  /// The `gstreamer` store's folder, which GStreamer's registry is kept in; nil leaves
  /// GStreamer its own default.
  public var gstreamer: URL?
  /// The environment the launcher would otherwise pass on, which Wine's leaves out what
  /// it must (`WineEnvironment.make`).
  public var inherited: [String: String]
  /// The caller's own variables, added last, never replacing `WINEPREFIX` or `USER`.
  public var variables: [String: String]
  /// The caller's in-process plugins, given through `WINEMAC_PLUGINS` when the version has
  /// `plugin-hook`, and not at all otherwise.
  public var plugins: [URL]
  /// What starts Wine's programs: plainly, unless told otherwise.
  public var runner: any WineProgramRunner
  /// Where each program's output is kept while it's streamed.
  public var outputFolder: URL

  /// Programs in an open session, each part given or its default.
  public init(
    session: WineLaunchSession, gstreamer: URL?,
    inherited: [String: String] = ProcessInfo.processInfo.environment,
    variables: [String: String] = [:], plugins: [URL] = [],
    runner: any WineProgramRunner = PlainWineProgramRunner(),
    outputFolder: URL = FileManager.default.temporaryDirectory
  ) {
    self.session = session
    self.gstreamer = gstreamer
    self.inherited = inherited
    self.variables = variables
    self.plugins = plugins
    self.runner = runner
    self.outputFolder = outputFolder
  }

  /// Wine in the app, its prefix the session's mount point.
  public var installation: WineInstallation { session.installation }

  /// The environment a program is given. `accessory` keeps it, and what it starts, as an
  /// accessory, with no Dock icon and never brought to the front, when the version has
  /// `activation-policy`: for a program other than the main one.
  public func environment(accessory: Bool = false) -> [String: String] {
    WineEnvironment.make(
      for: installation, inherited: inherited, gstreamerStore: gstreamer, variables: variables,
      plugins: plugins, accessory: accessory)
  }

  /// Wine at the session's mount point, for shutting it down; `leftovers` are the programs
  /// that never end by themselves, by Windows name.
  public func server(leftovers: Set<String> = []) -> WineServer {
    WineServer(
      installation: installation, runner: runner, environment: environment(),
      leftovers: leftovers)
  }

  // MARK: Windows processes

  /// Wine's processes in the session now.
  public func processes() -> [WineProcess] { WineProcesses(installation).list() }

  /// Wine's processes whose exe is `name` (`game.exe`), matched without case: a game a
  /// launch through Steam or Big Fish starts, which isn't the program the caller started.
  public func processes(named name: String) -> [WineProcess] {
    WineProcesses(installation).named(name)
  }

  /// Waits for a process whose exe is `name`, until `deadline`; nil if none came, or the
  /// task was cancelled.
  public func waitForProcess(
    named name: String, until deadline: Date = .distantFuture,
    poll: Duration = .milliseconds(200)
  ) async -> WineProcess? {
    while !Task.isCancelled {
      if let found = processes(named: name).first { return found }
      if Date() >= deadline { return nil }
      try? await Task.sleep(for: poll)
    }
    return nil
  }

  /// Waits until only Wine's system programs and `leftovers` are left, until `deadline`;
  /// whether that came.
  public func waitForPrograms(
    leftovers: Set<String> = [], until deadline: Date = .distantFuture,
    poll: Duration = .milliseconds(200)
  ) async -> Bool {
    while !Task.isCancelled, Date() < deadline {
      if WineProcesses.onlySystemPrograms(processes(), leftovers: leftovers) { return true }
      try? await Task.sleep(for: poll)
    }
    return WineProcesses.onlySystemPrograms(processes(), leftovers: leftovers)
  }

  // MARK: Running

  /// Starts Wine's desktop, `wine wineboot`, and waits for it with no limit, as the
  /// module's runner does before a program with no server alive: its exit status.
  @discardableResult
  public func startDesktop() async throws -> Int32 {
    let program = try await runner.start(
      WineProgramLaunch(
        executable: installation.wineProgram, arguments: ["wineboot"],
        environment: environment(), workingFolder: installation.contents))
    let status = await program.wait(until: .distantFuture)
    try Task.checkCancellation()
    return status ?? -1
  }

  /// Starts a program: `command` read as the runner reads a `RUN`'s
  /// (`C:\Game\game.exe -windowed`, `wine regedit /S x.reg`), after `options`' paths are
  /// cleared; refused with a display mode, which isn't built. Its output, and its errors,
  /// are streamed as it runs (``WineRun/output``).
  public func start(
    _ command: String, options: WineLaunchOptions = WineLaunchOptions(), accessory: Bool = false
  ) async throws -> WineRun {
    try await start(
      WineCommand.read(command, in: installation), options: options, accessory: accessory)
  }

  /// Starts a command already read.
  public func start(
    _ command: WineCommand, options: WineLaunchOptions = WineLaunchOptions(),
    accessory: Bool = false
  ) async throws -> WineRun {
    try prepare(options)
    let output = outputFolder.appending(path: "wine-output-\(UUID().uuidString).log")
    FileManager.default.createFile(atPath: output.path(percentEncoded: false), contents: nil)
    let started = Date()
    let program = try await runner.start(
      WineProgramLaunch(
        executable: command.program, arguments: command.arguments,
        environment: environment(accessory: accessory), workingFolder: installation.contents,
        output: output))
    return WineRun(
      program: program, output: output, started: started, cleanExit: options.cleanExit,
      prefix: installation.prefix)
  }

  /// What `options` do before a program starts: a display mode refused, as `WineKit`
  /// doesn't carry the program that sets it, then each of `clear`'s paths removed from the
  /// attached image. The paths removed.
  @discardableResult
  public func prepare(_ options: WineLaunchOptions) throws -> [String] {
    try options.check()
    if options.displayMode != nil {
      throw WineError(
        "--display-mode isn't built yet: the module doesn't carry display_mode.exe, the "
          + "Windows program that sets it, so a step given it can't be run")
    }
    return try options.clear.filter { try WineCommand.clear($0, in: installation.prefix) }
  }

  /// Shuts Wine down, a session counting as done once only system programs and
  /// `leftovers` are left (docs/modules/wine.md § "Sharing a Wine server").
  @discardableResult
  public func shutDown(leftovers: Set<String> = []) async throws -> WineServer.Report {
    try await server(leftovers: leftovers).shutDown()
  }
}

/// A program a caller started (``WinePrograms/start(_:options:accessory:)-swift.method``):
/// its process, its output as it comes, and its end.
public final class WineRun: Sendable {
  /// The program, `bin/wine` running it.
  public let program: any RunningWineProgram
  /// Its output and errors, line by line, as it writes them, ending once it has ended and
  /// all it wrote has been read. Read once.
  public let output: AsyncStream<String>
  /// When it started.
  public let started: Date
  /// The file its output is kept in until it has ended.
  public let outputFile: URL
  private let cleanExit: WineLaunchOptions.CleanExit?
  private let prefix: URL

  init(
    program: any RunningWineProgram, output: URL, started: Date,
    cleanExit: WineLaunchOptions.CleanExit?, prefix: URL
  ) {
    self.program = program
    self.outputFile = output
    self.started = started
    self.cleanExit = cleanExit
    self.prefix = prefix
    let (stream, lines) = AsyncStream<String>.makeStream()
    self.output = stream
    Task.detached { await Self.follow(output, of: program, into: lines) }
  }

  deinit {
    try? FileManager.default.removeItem(at: outputFile)
  }

  /// Its process id.
  public var processIdentifier: pid_t { program.processIdentifier }

  /// Waits for it to end, with no limit: its exit status, or -1 when it was ended
  /// unseen. Cancelled, it ends the program and returns.
  @discardableResult
  public func wait() async -> Int32 {
    await program.wait(until: .distantFuture) ?? -1
  }

  /// Ends it, `SIGTERM` then `SIGKILL`.
  public func end() async { await program.end() }

  /// Whether a status other than 0 is a clean quit all the same: its `--clean-exit-log`,
  /// written since it started, has its line. False with no `cleanExit`, and for 0.
  public func quitCleanly(status: Int32) -> Bool {
    guard status != 0, let cleanExit else { return false }
    return cleanExit.says(started: started, prefix: prefix)
  }

  /// Whether its output said it found no display (`nodrv_CreateWindow`), which a loaded
  /// Mac can cause: the module runs such a program once more.
  public var foundNoDisplay: Bool {
    let data = FileManager.default.contents(atPath: outputFile.path(percentEncoded: false))
    return data.map { String(decoding: $0, as: UTF8.self).contains(Self.noDisplay) } ?? false
  }

  /// What a program printing it found: no display.
  public static let noDisplay = "nodrv_CreateWindow"

  /// Reads the file as it grows, a line at a time, until the program has ended and the
  /// file is read to its end; the last line given even without its line break.
  static func follow(
    _ file: URL, of program: any RunningWineProgram,
    into lines: AsyncStream<String>.Continuation
  ) async {
    defer { lines.finish() }
    guard let handle = try? FileHandle(forReadingFrom: file) else { return }
    defer { try? handle.close() }
    var pending = Data()
    while true {
      let ended = program.exitStatus != nil
      let chunk = (try? handle.readToEnd()) ?? nil
      if let chunk, !chunk.isEmpty {
        pending.append(chunk)
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
          lines.yield(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
          pending.removeSubrange(pending.startIndex...end)
        }
      }
      if ended {
        if !pending.isEmpty { lines.yield(String(decoding: pending, as: UTF8.self)) }
        return
      }
      await pause(.milliseconds(50))
    }
  }
}
