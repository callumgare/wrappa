import AppKit
import WineHostKit
import WineKit
import WrappaExtensionKit

/// The launch's Wine programs' windows, shown as the app's own: one `WineHostService` and
/// one `WineWindowHost`, made when a program first asks, for the app's one Wine
/// (docs/modules/wine/running-programs.md § "A program's windows in the app's own";
/// docs/internals/launcher.md § "Wine's windows").
@MainActor
final class WineWindows: LaunchWindowHost {
  private let name: String
  private var host: WineWindowHost?
  private var asking = ClosingAsked.none
  /// A quit was asked of the programs and hasn't ended them yet.
  private(set) var quitAsked = false

  init(name: String) {
    self.name = name
  }

  /// Whether a program is connected, so a quit is theirs to answer first.
  var hasPrograms: Bool { !(host?.service.current.isEmpty ?? true) }

  /// Whether a program's window is there, shown or minimised.
  var hasWindows: Bool { !(host?.programWindows.isEmpty ?? true) }

  func hostPrograms(
    wineFolder: URL, wineFeatures: Set<String>, askingBeforeClosing: ClosingAsked,
    log: @escaping @Sendable (String) -> Void
  ) async throws -> [String: String] {
    asking = asking.adding(askingBeforeClosing)
    if let host {
      guard Access.realPath(host.service.wineFolder) == Access.realPath(wineFolder) else {
        throw WineError(
          "the app shows the windows of one Wine, \(host.service.wineFolder.path), not "
            + wineFolder.path)
      }
      return host.service.environment
    }
    let service = try WineHostService(wineFolder: wineFolder, log: log)
    let features = Set(wineFeatures.compactMap(WineFeature.init(rawValue:)))
    let host = WineWindowHost(
      service: service, clock: WineHostClock(features: features), log: log)
    host.onWindowShown = { window in
      log("shown: \(window.connection.exeName)'s \"\(window.programTitle)\" at \(window.frame)")
    }
    // docs/modules/wine/running-programs.md § "A program's windows in the app's own" - the red
    // button closes as Windows would, or asks first for a program --ask-before-closing names.
    host.onCloseRequested = { [weak self, weak host] window in
      guard let self, let host else { return }
      if self.asking.asks(window.connection.exeName) {
        host.askToQuit(window, name: self.name)
      } else {
        host.close(window)
      }
    }
    host.installWindowMenu()
    self.host = host
    return service.environment
  }

  /// Asks every program to quit, as Windows would at log out: each answers as it would
  /// there, and the launch ends once they've gone.
  func requestQuit() {
    quitAsked = true
    host?.requestQuit()
  }
}
