import Foundation
import WineKit
import WrappaExtensionKit

// A launch's Wine programs' windows shown as the app's own, by wrappa's launcher
// (docs/modules/wine/running-programs.md § "A program's windows in the app's own").
extension WineRunner {
  /// The runner's options at launch that choose where a program's windows are: not
  /// `WineKit`'s launch options, as a caller's own launcher hosts them itself.
  static let hostOptions: Set<String> = ["windows", "ask-before-closing"]

  /// `--windows` (`app` or `wine`) and `--ask-before-closing[=<exe>]`'s values; a warning
  /// when the second can do nothing.
  static func checkHostOptions(_ options: [CallOption], _ step: any StepContext) throws {
    let windows = try windowsOption(options, step)
    let asking = try closingAsked(options, step)
    if windows == "wine", asking != .none, step.phase == .plan,
      let plan = step as? any CorePlanContext
    {
      plan.warn(
        "--ask-before-closing does nothing with --windows=wine: a program's windows are "
          + "Wine's own, which its menu closes")
    }
  }

  /// Where a `RUN`'s program's windows are: `app` (the default) or `wine`.
  static func windowsOption(_ options: [CallOption], _ step: any StepContext) throws -> String {
    guard let option = options.last(where: { $0.name == "windows" }) else { return "app" }
    let value = option.value?.stringValue ?? ""
    guard value == "app" || value == "wine" else {
      throw step.refuse(
        "--windows takes app (a program's windows are the app's own) or wine (Wine's own), "
          + "not \(value.isEmpty ? "nothing" : value)")
    }
    return value
  }

  /// The programs whose windows ask the person before they close: every one for a bare
  /// `--ask-before-closing`, else each exe one names.
  static func closingAsked(_ options: [CallOption], _ step: any StepContext) throws
    -> ClosingAsked
  {
    var asking = ClosingAsked.none
    for option in options where option.name == "ask-before-closing" {
      switch option.value {
      case nil, .bool(true)?:
        asking = asking.adding(ClosingAsked(everyProgram: true))
      case .string(let exe)? where !exe.isEmpty && !exe.contains("\\") && !exe.contains("/"):
        asking = asking.adding(ClosingAsked(programs: [exe]))
      default:
        throw step.refuse(
          "--ask-before-closing takes an exe's name (Game.exe), or nothing for every program")
      }
    }
    return asking
  }

  /// What a program is given to reach the launcher's window host: nothing with
  /// `--windows=wine`, with no host (a headless launch), or on a Wine without
  /// `app-embedded`, whose windows stay Wine's own.
  static func hostEnvironment(
    _ options: [CallOption], session: WineLaunchSession, _ step: any StepContext,
    log: @escaping @Sendable (String) -> Void
  ) async throws -> [String: String] {
    try await hostEnvironment(
      windows: try windowsOption(options, step), asking: try closingAsked(options, step),
      host: (step as? any CoreModuleStepContext)?.windowHost,
      wine: HostedWine(
        folder: session.installation.wine, features: session.installation.features,
        version: session.record.wine.version),
      log: log)
  }

  /// The Wine a program is hosted from.
  struct HostedWine {
    var folder: URL
    var features: Set<WineFeature>
    var version: String
  }

  /// `hostEnvironment`'s decisions, from what the `RUN` gives, the host there is and the Wine.
  /// A host that fails leaves the program in Wine's own windows, saying why.
  static func hostEnvironment(
    windows: String, asking: ClosingAsked, host: (any LaunchWindowHost)?, wine: HostedWine,
    log: @escaping @Sendable (String) -> Void
  ) async throws -> [String: String] {
    guard windows == "app", let host else { return [:] }
    guard wine.features.contains(.appEmbedded) else {
      log("Wine \(wine.version) hasn't app-embedded: its windows are its own")
      return [:]
    }
    do {
      return try await host.hostPrograms(
        wineFolder: wine.folder, wineFeatures: Set(wine.features.map(\.rawValue)),
        askingBeforeClosing: asking, log: { log("window host: \($0)") })
    } catch {
      log("the app couldn't show the program's windows as its own: \(error)")
      return [:]
    }
  }
}

extension WineLaunchSessions {
  /// As the session opens, before Wine runs: every program's windows go to the launcher's
  /// host, when there's one and the Wine has `app-embedded`. A program is hosted only when
  /// it's given the host's environment, so one run with `--windows=wine` isn't
  /// (docs/modules/wine/running-programs.md § "A program's windows in the app's own").
  static func sendWindowsToHost(_ session: WineLaunchSession, _ step: any StepContext) {
    let core = step as? any CoreModuleStepContext
    guard core?.windowHost != nil, session.installation.features.contains(.appEmbedded) else {
      return
    }
    do {
      try session.sendWindowsToHost()
    } catch {
      core?.log("programs' windows stay Wine's own: \(error)")
    }
  }
}
