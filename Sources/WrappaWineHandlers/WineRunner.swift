import Darwin
import Foundation
import WineKit
import WrappaExtensionKit

/// The command runner for Wine's commands: `wine …`, `wineserver …`, a Windows path, or
/// the tree's `wine` by its path, each run with Wine's environment, in the step's sandbox
/// at build (docs/modules/wine.md § "Running programs").
struct WineRunner: WrappaCommandRunner {
  /// `RUN`'s and `START`'s own options, which a runner is given but never takes
  /// (docs/extensions/extension-points.md § "Its options").
  static let runsOwn: Set<String> = [
    "network", "uses", "mount", "monitor-process", "ready-when", "fail-when", "done-when",
    "timeout",
  ]

  /// The runner's own options at build.
  static let ownAtBuild: Set<String> = ["display-mode"]

  /// What a program printing it found: no display.
  static let noDisplay = "nodrv_CreateWindow"

  /// The wait for what a program leaves running: 5 minutes, unless the `RUN`'s
  /// `--timeout` gives one (docs/modules/wine.md § "Running programs").
  static let defaultWait: TimeInterval = 300

  func resolve(_ command: JSONValue, context: RequestContext) async throws -> CommandResolution {
    guard let text = command.stringValue else { return .notMine }
    return WineCommand.claims(text, in: WineTree.planned) ? .handle : .notMine
  }

  func body(_ step: any StepContext, running run: CommandUse) async throws {
    let text = run.command.stringValue ?? ""
    let words = WineCommand.words(text)
    guard step.usedIn == .build else {
      throw step.refuse(
        "the wine module runs Wine in a launch from a later milestone: only a build's RUN and "
          + "START of Wine's commands are run yet")
    }
    let isServer =
      words.first.map { $0 == "wineserver" || $0.hasSuffix("/bin/wineserver") }
      ?? false
    try Self.checkOptions(run.options, step)
    if run.process != nil {
      guard isServer else {
        throw step.refuse(
          "START of a Wine command runs wineserver only, as Wine's session; a Windows program "
            + "is run by RUN")
      }
      try await step.process(ready: true, stop: ["wine": "shut-down"])
    }
    if step.phase == .plan, let plan = step as? any CorePlanContext {
      let version = try WineState.requireInstalled(step.states, for: text)
      plan.carry("version", WineState.json(version))
      if let server = Self.startedServer(plan.requestContext) {
        plan.carry("server", .number(Double(server)))
      }
      if let timeout = run.options.first(where: { $0.name == "timeout" })?.value {
        plan.carry("timeout", timeout)
      }
    }
    try await WineAtBuild.declareNeeds(step)
    let label = words.prefix(2).joined(separator: " ")
    try await step.work(label.isEmpty ? "wine" : label) {
      let carried = run.context.json["carried"]
      let version = WineState.version(from: carried?["version"])
      let wine = try await WineAtBuild.make(step, version: version)
      if run.options.contains(where: { $0.name == "display-mode" }) {
        throw step.refuse(
          "--display-mode isn't built yet: the module doesn't carry display_mode.exe, the "
            + "Windows program that sets it, so a step given it can't be run")
      }
      let command = try WineCommand.read(text, in: wine.installation)
      if run.process != nil {
        try await Self.startServer(command, wine, step)
      } else {
        try await Self.runProgram(
          command, wine, step, server: carried?["server"]?.intValue,
          wait: Self.seconds(carried?["timeout"]) ?? Self.defaultWait)
      }
    }
  }

  /// Every option is `RUN`'s own or the runner's: any other fails the plan, naming it.
  static func checkOptions(_ options: [CallOption], _ step: any StepContext) throws {
    for option in options where !runsOwn.contains(option.name) {
      guard ownAtBuild.contains(option.name) else {
        throw step.refuse(
          "the wine module's runner takes no --\(option.name): at build it takes --display-mode")
      }
      if option.name == "display-mode" {
        try checkDisplayMode(option.value?.stringValue ?? "", step)
      }
    }
  }

  /// `<w>x<h>[x<depth>]`, each size 320 to 8192, the depth 8, 16 or 32
  /// (docs/modules/wine.md § "Running programs" - --display-mode at build).
  static func checkDisplayMode(_ text: String, _ step: any StepContext) throws {
    let parts = text.split(separator: "x", omittingEmptySubsequences: false).map { Int($0) }
    let sizes = parts.prefix(2)
    let valid =
      (parts.count == 2 || parts.count == 3)
      && sizes.allSatisfy { ($0 ?? 0) >= 320 && ($0 ?? 0) <= 8192 }
      && (parts.count == 2 || [8, 16, 32].contains(parts[2] ?? 0))
    guard valid else {
      throw step.refuse(
        "--display-mode=\(text) isn't a display mode: it's <width>x<height>[x<depth>], each "
          + "size 320 to 8192 and the depth 8, 16 or 32")
    }
  }

  /// The position among `alive`'s processes of a `wineserver` this runner started, which
  /// a `RUN` beside it hands Wine's services to.
  static func startedServer(_ context: JSONValue) -> Int? {
    let processes = (context["alive"]?.arrayValue ?? []).filter { $0["command"] != nil }
    return processes.firstIndex {
      $0["by-this-handler"] == true
        && ($0["command"]?.stringValue.map { WineCommand.words($0).first == "wineserver" } ?? false)
    }
  }

  static func seconds(_ value: JSONValue?) -> TimeInterval? {
    if let number = value?.numberValue { return number }
    guard let text = value?.stringValue else { return nil }
    let units: [(String, Double)] = [("ms", 0.001), ("s", 1), ("m", 60), ("h", 3600)]
    for (unit, factor) in units where text.hasSuffix(unit) {
      if let number = Double(text.dropLast(unit.count)) { return number * factor }
    }
    return Double(text)
  }

  // MARK: START wineserver

  /// docs/modules/wine.md § "Sharing a Wine server" - START wineserver: leftovers cleared,
  /// ready once its socket is there.
  static func startServer(_ command: WineCommand, _ wine: WineAtBuild, _ step: any StepContext)
    async throws
  {
    try await wine.server.clearLeftovers()
    let output = FileManager.default.temporaryDirectory.appending(
      path: "wrappa-wineserver-output-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: output) }
    let program = try await wine.runner.start(
      WineProgramLaunch(
        executable: command.program, arguments: command.arguments,
        environment: wine.environment, output: output))
    try await step.started(
      command.program.path(percentEncoded: false), pid: program.processIdentifier)
    let socket = WineAtBuild.serverSocket(for: wine.installation.prefix)
    while program.exitStatus == nil {
      if let socket, FileManager.default.fileExists(atPath: socket.path(percentEncoded: false)) {
        try await step.ready()
        break
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    let status = await program.wait(until: .distantFuture) ?? -1
    if status != 0 {
      throw step.refuse("wineserver exited \(status)" + Self.lastLines(output))
    }
  }

  /// The last lines a program wrote, to end a failure's message with, or nothing.
  static func lastLines(_ output: URL, count: Int = 10) -> String {
    guard let data = FileManager.default.contents(atPath: output.path(percentEncoded: false))
    else { return "" }
    let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").suffix(count)
    return lines.isEmpty ? "" : ":\n" + lines.joined(separator: "\n")
  }

  /// Stops a started server: Wine shut down, from its `wineserver -k`
  /// (docs/modules/wine.md § "Sharing a Wine server").
  func stop(_ input: JSONValue, pid: Int32) async throws {
    guard let path = Self.serverProgram(of: pid) else {
      // Not a wineserver the runner knows: ended as any process is.
      _ = kill(pid, SIGTERM)
      return
    }
    // <Contents>/SharedSupport/wine/bin/wineserver
    let contents = URL(fileURLWithPath: path).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let installation = WineTree.installation(contents, version: WineVersion(id: ""))
    let server = WineServer(
      installation: installation, runner: PlainWineProgramRunner(),
      environment: WineEnvironment.make(for: installation))
    _ = try await server.shutDown()
    while kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(50)) }
  }

  /// The path of the `bin/wineserver` a process runs: its executable, or, for a script
  /// run by its interpreter, the argument naming it; nil if it runs neither.
  static func serverProgram(of pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    let executable =
      length > 0
      ? String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
      : nil
    return ([executable].compactMap { $0 } + arguments(of: pid)).first {
      $0.hasSuffix("/bin/wineserver")
    }
  }

  /// A process's arguments, from `KERN_PROCARGS2`: `argc`, the executable's path,
  /// padding, then each argument ending in a 0; empty if they can't be read.
  static func arguments(of pid: pid_t) -> [String] {
    var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
    let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    var strings = bytes[4..<size].split(separator: 0, omittingEmptySubsequences: true)
      .map { String(decoding: $0, as: UTF8.self) }
    guard !strings.isEmpty else { return [] }
    strings.removeFirst()  // the executable's path
    return Array(strings.prefix(count))
  }

  // MARK: RUN

  /// docs/modules/wine.md § "Running programs": the desktop first unless a started server
  /// is alive, the program (once more if it found no display), its leftovers waited for
  /// with a limit, then Wine shut down, or beside a server its new services handed over.
  static func runProgram(
    _ command: WineCommand, _ wine: WineAtBuild, _ step: any StepContext, server: Int?,
    wait: TimeInterval
  ) async throws {
    let processes = WineProcesses(wine.installation)
    if server == nil {
      try await wine.server.clearLeftovers()
      wine.log("starting Wine's desktop: wine wineboot")
      try await wine.run(wine.installation.wineProgram, ["wineboot"])
    }
    let before = Set(processes.list().map(\.pid))
    let output = FileManager.default.temporaryDirectory.appending(
      path: "wrappa-wine-output-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: output) }
    var status = try await wine.run(command.program, command.arguments, output: output)
    if Self.foundNoDisplay(output) {
      wine.log("the program found no display (\(noDisplay)): running it once more")
      try? FileManager.default.removeItem(at: output)
      status = try await wine.run(command.program, command.arguments, output: output)
      if Self.foundNoDisplay(output) {
        try? await wine.shutDown()
        throw step.refuse("the program found no display (\(noDisplay)), twice")
      }
    }
    let done = await Self.waitForPrograms(processes, limit: wait)
    if !done {
      let left = processes.list().filter { !WineProcesses.systemPrograms.contains($0.name) }
      wine.log(
        "Wine's programs still running after the step's wait: "
          + left.map(\.name).joined(separator: ", ") + "; ending them")
    }
    if let server {
      if !done {
        WineProcesses.kill(
          processes.list().filter { !WineProcesses.systemPrograms.contains($0.name) })
      }
      let handed = processes.list().filter {
        WineProcesses.systemPrograms.contains($0.name) && !before.contains($0.pid)
      }
      if !handed.isEmpty { try await step.belongsTo(handed.map(\.pid), process: server) }
    } else {
      try await wine.shutDown()
    }
    if status != 0 {
      throw step.refuse(
        "\(command.program.lastPathComponent) exited \(status)" + Self.lastLines(output))
    }
  }

  static func foundNoDisplay(_ output: URL) -> Bool {
    guard let data = FileManager.default.contents(atPath: output.path(percentEncoded: false))
    else { return false }
    return String(decoding: data, as: UTF8.self).contains(noDisplay)
  }

  /// Waits until only Wine's system programs are left, counting a second as half while
  /// the Mac is heavily loaded; whether that came within the limit.
  static func waitForPrograms(_ processes: WineProcesses, limit: TimeInterval) async -> Bool {
    var counted: TimeInterval = 0
    let poll: TimeInterval = 0.2
    while counted < limit {
      if WineProcesses.onlySystemPrograms(processes.list()) { return true }
      try? await Task.sleep(for: .seconds(poll))
      counted += WineServer.macIsHeavilyLoaded() ? poll / 2 : poll
    }
    return WineProcesses.onlySystemPrograms(processes.list())
  }
}
