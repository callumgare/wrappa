import Darwin
import Foundation
import WineKit
import WrappaExtensionKit

/// The command runner for Wine's commands: `wine …`, `wineserver …`, a Windows path, or
/// the tree's `wine` by its path, each run with Wine's environment, in the step's sandbox
/// at build (docs/modules/wine/running-programs.md § "Running programs").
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

  /// The wait for what a program leaves running: 5 minutes, cut short to the time its
  /// step's `--timeout` leaves (docs/modules/wine/running-programs.md § "Running programs").
  static let defaultWait: TimeInterval = 300

  func resolve(_ command: JSONValue, context: RequestContext) async throws -> CommandResolution {
    guard let text = command.stringValue else { return .notMine }
    return WineCommand.claims(text, in: WineTree.planned) ? .handle : .notMine
  }

  func body(_ step: any StepContext, running run: CommandUse) async throws {
    let text = run.command.stringValue ?? ""
    do {
      try WineCommand.requireOneCommand(text)
    } catch let error as WineError {
      throw step.refuse(error.message)
    }
    let words = WineCommand.words(text)
    let isServer =
      words.first.map { $0 == "wineserver" || $0.hasSuffix("/bin/wineserver") }
      ?? false
    let isStart = run.process?["started-by"]?.stringValue == "START"
    try Self.checkOptions(run.options, step, isStart: isStart && isServer)
    // A START's command is the session's server; a RUN given a signal that takes its
    // process (--monitor-process, --fail-when, --done-when) is run as any RUN is, its
    // program the process (docs/modules/wine/running-programs.md § "Running programs" - --monitor-process).
    let asProcess = run.process != nil && !isStart
    if isStart {
      guard isServer else {
        throw step.refuse(
          "START of a Wine command runs wineserver only, as Wine's session; a Windows program "
            + "is run by RUN")
      }
      try await step.process(ready: true, stop: ["wine": "shut-down"])
    }
    let what = isStart ? "START \(text)" : "RUN \(text)"
    if step.phase == .plan, let plan = step as? any CorePlanContext {
      let version = try WineState.requireInstalled(step.states, for: text)
      if step.usedIn == .launch {
        try WineState.requireMade(step.states, for: what)
      } else {
        try WineState.requireCreated(step.states, for: what)
      }
      plan.carry("version", WineState.json(version))
      plan.carry("mac-drives", step.states[WineState.macDrives] ?? [:])
      if let server = Self.startedServer(plan.requestContext) {
        plan.carry("server", .number(Double(server)))
      }
    }
    let label = words.prefix(2).joined(separator: " ")
    if step.usedIn == .launch {
      try await WineLaunch.declareNeeds(step, runner: true)
      try await step.work(label.isEmpty ? "wine" : label) {
        try await Self.runAtLaunch(text, run, step, isStart: isStart, asProcess: asProcess)
      }
      return
    }
    try await WineAtBuild.declareNeeds(step)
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
      let macDrives = BuildSession.macDrives(carried?["mac-drives"])
      if isStart {
        let session = BuildSession(installation: wine.installation)
        try await Self.startServer(
          command, wine, step, open: { try await session.open(macDrives: macDrives) },
          close: { try await session.close() })
      } else {
        try await Self.runProgram(
          command, wine, step, server: carried?["server"]?.intValue,
          wait: Self.leftoverWait(step, timeLeft: run.timeLeft), asProcess: asProcess,
          session: macDrives)
      }
    }
  }

  /// `<w>x<h>[x<depth>]`, each size 320 to 8192, the depth 8, 16 or 32
  /// (docs/modules/wine/running-programs.md § "Running programs" - --display-mode at build).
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

  /// The last lines a program wrote, to end a failure's message with, or nothing.
  static func lastLines(_ output: URL, count: Int = 10) -> String {
    guard let data = FileManager.default.contents(atPath: output.path(percentEncoded: false))
    else { return "" }
    let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").suffix(count)
    return lines.isEmpty ? "" : ":\n" + lines.joined(separator: "\n")
  }
}
