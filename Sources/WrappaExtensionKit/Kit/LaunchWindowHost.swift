import Foundation

/// What shows a program's windows as the app's own, offered to a core module's launch code
/// by wrappa's launcher. The launcher alone may use AppKit, so it holds the windows; a
/// module's code asks it for what its programs need to reach them. A headless launch, and
/// any outside the launcher, offers none.
///
/// docs/modules/wine/running-programs.md § "A program's windows in the app's own"
package protocol LaunchWindowHost: Sendable {
  /// Readies the host for programs of the Wine at `wineFolder` (`SharedSupport/wine`), whose
  /// features are `wineFeatures` (by name, as the wine module's versions list them), and
  /// returns the environment a program is given to reach it. `askingBeforeClosing` adds the
  /// programs whose windows ask the person before they close. What the host has to say goes
  /// to `log`, the launch's (the first call's, as the host is made then).
  func hostPrograms(
    wineFolder: URL, wineFeatures: Set<String>, askingBeforeClosing: ClosingAsked,
    log: @escaping @Sendable (String) -> Void
  ) async throws -> [String: String]
}

/// Which programs' windows ask the person before they close: every program's, or those of
/// the exes named.
package struct ClosingAsked: Sendable, Equatable {
  /// Every hosted program's windows ask.
  package var everyProgram: Bool
  /// The exes whose windows ask (`Game.exe`), compared without regard to case.
  package var programs: Set<String>

  package init(everyProgram: Bool = false, programs: Set<String> = []) {
    self.everyProgram = everyProgram
    self.programs = Set(programs.map { $0.lowercased() })
  }

  /// No program's windows ask.
  package static let none = ClosingAsked()

  /// Whether a window of the program `exe` asks.
  package func asks(_ exe: String) -> Bool {
    everyProgram || programs.contains(exe.lowercased())
  }

  /// What either asks.
  package func adding(_ other: ClosingAsked) -> ClosingAsked {
    ClosingAsked(
      everyProgram: everyProgram || other.everyProgram, programs: programs.union(other.programs))
  }
}
