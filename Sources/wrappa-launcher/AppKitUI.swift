import AppKit
import WrappaExtensionKit
import WrappaLaunch

/// The launcher's error window, its Dock icon and its menu: what a launch asks to show,
/// shown with AppKit. The launch's logic is `LaunchSession`'s, which never calls AppKit;
/// this only shows what it's asked, and tells the session when the person quits or comes
/// back to the app. Its one window is a plain AppKit alert, made in code.
///
/// See docs/app-runtime.md § "The error window",
/// docs/app-runtime.md § "The Dock" and
/// docs/internals/launcher.md § "Windows and the Dock".
@MainActor
final class AppKitUI: NSObject, LaunchUI, NSApplicationDelegate {
  private let name: String
  /// What it's asked, recorded too when the launcher is given `--record-ui`, for
  /// Scripts/check-launcher-gui.
  private let recording: RecordingUI?
  /// The session it shows, set once both are made.
  var session: LaunchSession?
  /// The error window while it's up, so a quit can dismiss it, and what's waiting for it
  /// to be dismissed.
  private var errorAlert: NSAlert?
  private var errorDismissed: CheckedContinuation<Void, Never>?
  private var quitting = false
  private var log: URL?
  /// The launch's Wine programs' windows, shown as the app's own.
  private let wineWindows: WineWindows
  nonisolated let windowHost: (any LaunchWindowHost)?

  init(name: String, recording: RecordingUI?) {
    self.name = name
    self.recording = recording
    let wineWindows = WineWindows(name: name)
    self.wineWindows = wineWindows
    windowHost = wineWindows
  }

  // MARK: LaunchUI

  /// docs/app-runtime.md § "The error window" - an alert, for a launch that failed, with
  /// what happened, Show Log and Quit. It returns once the alert is
  /// dismissed, however it is: Quit, or a quit while it's up. A quit that came before it
  /// could be shown shows nothing, and the launch is a quit.
  ///
  /// The alert's window is shown as an ordinary window, never run modally: a modal loop
  /// started from the main queue keeps the main queue's blocks, the main actor's work and
  /// the quitting signals' handlers from running until it ends, and AppKit doesn't act on
  /// the quit Apple event while an app-modal loop runs
  /// (docs/internals/launcher.md § "Windows and the Dock").
  func showError(_ failure: LaunchFailure, log: URL?) async -> Bool {
    _ = await recording?.showError(failure, log: log)
    // Checked after the await above, nothing else coming between it and the alert.
    guard !quitting else { return false }
    self.log = log
    let alert = makeErrorAlert(failure, log: log)
    errorAlert = alert
    NSApp.activate()
    alert.window.center()
    alert.window.makeKeyAndOrderFront(nil)
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      errorDismissed = done
    }
    return true
  }

  func finished(_ outcome: LaunchOutcome) async {
    await recording?.finished(outcome)
  }

  // MARK: Quitting

  /// docs/app-runtime.md § "Quitting" - ⌘Q or the app menu's Quit, the Dock menu's Quit, the quit Apple event, or a quitting signal.
  /// The session ends the launch's processes; the launcher exits once it has.
  func quit(signal: Int32 = SIGTERM) {
    if errorAlert != nil {
      // The launch has ended: a quit only dismisses the error window.
      dismissError()
      return
    }
    guard !quitting else { return }
    quitting = true
    guard let session else { return }
    Task { await session.quit(signal: signal) }
  }

  // MARK: NSApplicationDelegate

  /// The launcher exits by itself once the launch has ended, with its exit status, so a
  /// quit here waits for that rather than letting AppKit end the process.
  ///
  /// docs/app-runtime.md § "Quitting" - while a program's windows are the app's own, a first
  /// quit is the program's to answer, as on Windows; a second ends the launch.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if errorAlert == nil, !quitting, wineWindows.hasPrograms, !wineWindows.quitAsked {
      wineWindows.requestQuit()
      return .terminateCancel
    }
    quit()
    return .terminateLater
  }

  /// docs/app-runtime.md § "The Dock" - clicked in the Dock: the newest process of the
  /// launch with a window on screen comes forward; with none, the error window, if it's
  /// up.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
    -> Bool
  {
    if let errorAlert {
      // The launch has ended, and its error window is the launcher's own.
      errorAlert.window.makeKeyAndOrderFront(nil)
      return false
    }
    // A program's windows that are the app's own come forward as any app's do, a
    // minimised one put back.
    if wineWindows.hasWindows { return true }
    handFront()
    return false
  }

  /// docs/app-runtime.md § "The Dock" - chosen in ⌘-Tab, as for a click in the Dock.
  func applicationDidBecomeActive(_ notification: Notification) {
    handFront()
  }

  // MARK: The menu

  /// The app menu: About, Hide, Hide Others and Quit (⌘Q), as an app's has. Made in code,
  /// as the launcher has no nib.
  func installMainMenu() {
    let menu = NSMenu(title: name)
    menu.addItem(
      withTitle: "About \(name)",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    let others = menu.addItem(
      withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h")
    others.keyEquivalentModifierMask = [.command, .option]
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
    item.submenu = menu
    let main = NSMenu(title: "")
    main.addItem(item)
    NSApp.mainMenu = main
  }

  // MARK: Helpers

  /// Hands the front to the newest process of the launch with a window on screen, if
  /// there's one.
  private func handFront() {
    guard let session, errorAlert == nil else { return }
    Task {
      if let owner = await session.newestWindowOwner(), NSApp.isActive { bringForward(owner) }
    }
  }

  /// docs/internals/launcher.md § "Windows and the Dock" - `activate(from:)` makes the
  /// owner active, its window key, while the launcher is.
  private func bringForward(_ owner: pid_t) {
    NSRunningApplication(processIdentifier: owner)?.activate(from: .current, options: [])
  }

  /// The error window: an alert whose buttons are the launcher's own, as it's never run
  /// modally (an alert's own buttons end its modal loop).
  private func makeErrorAlert(_ failure: LaunchFailure, log: URL?) -> NSAlert {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "\(name) ended with an error"
    alert.informativeText = failure.message
    let quit = alert.addButton(withTitle: "Quit")
    quit.target = self
    quit.action = #selector(errorQuitPressed(_:))
    if log != nil {
      // Show Log leaves the alert up: only Quit, or a quit, dismisses it.
      let show = alert.addButton(withTitle: "Show Log")
      show.target = self
      show.action = #selector(showLog(_:))
    }
    alert.layout()
    alert.window.hidesOnDeactivate = false
    alert.window.isReleasedWhenClosed = false
    return alert
  }

  @objc private func errorQuitPressed(_ sender: Any?) {
    dismissError()
  }

  /// Takes the error window down, and lets `showError` return.
  private func dismissError() {
    guard let alert = errorAlert else { return }
    errorAlert = nil
    alert.window.orderOut(nil)
    errorDismissed?.resume()
    errorDismissed = nil
  }

  /// docs/app-runtime.md § "The error window" - Show Log shows the launch's
  /// log in the Finder.
  @objc private func showLog(_ sender: Any?) {
    guard let log else { return }
    NSWorkspace.shared.activateFileViewerSelecting([log])
  }
}
