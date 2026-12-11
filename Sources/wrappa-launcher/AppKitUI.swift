import AppKit
import WrappaLaunch

/// The launcher's windows, its Dock icon and its menu: what a launch asks to show,
/// shown with AppKit. The launch's logic is `LaunchSession`'s, which never calls AppKit;
/// this only shows what it's asked, and tells the session when the person quits or comes
/// back to the app. Its windows are plain AppKit, made in code.
///
/// See docs/app-runtime.md § "The loading and error windows",
/// docs/app-runtime.md § "The Dock" and
/// docs/implementation-notes.md § "The launcher's windows".
@MainActor
final class AppKitUI: NSObject, LaunchUI, NSApplicationDelegate, NSWindowDelegate {
  private let name: String
  /// What it's asked, recorded too when the launcher is given `--record-ui`, for
  /// Scripts/check-launcher-gui.
  private let recording: RecordingUI?
  /// The session it shows, set once both are made.
  var session: LaunchSession?
  private var loading: NSWindow?
  /// The loading window's line saying what the launch waits for, hidden while it says
  /// nothing.
  private var waitingLabel: NSTextField?
  /// What it says, kept for a loading window not shown yet.
  private var waitingText: String?
  /// The error window while it's up, so a quit can dismiss it, and what's waiting for it
  /// to be dismissed.
  private var errorAlert: NSAlert?
  private var errorDismissed: CheckedContinuation<Void, Never>?
  private var quitting = false
  private var log: URL?

  init(name: String, recording: RecordingUI?) {
    self.name = name
    self.recording = recording
  }

  // MARK: LaunchUI

  /// docs/app-runtime.md § "The loading and error windows" - the app's icon and name, a
  /// spinner, and Quit; shown at once, and closing it quits.
  func showLoading() async {
    await recording?.showLoading()
    guard !quitting else { return }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = name
    window.isReleasedWhenClosed = false
    window.delegate = self

    let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.translatesAutoresizingMaskIntoConstraints = false
    let title = NSTextField(labelWithString: name)
    title.font = .boldSystemFont(ofSize: NSFont.systemFontSize + 2)
    title.alignment = .center
    title.lineBreakMode = .byTruncatingTail
    let spinner = NSProgressIndicator()
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isIndeterminate = true
    spinner.startAnimation(nil)
    let quit = NSButton(title: "Quit", target: self, action: #selector(quitPressed(_:)))
    quit.keyEquivalent = "\u{1b}"
    let waiting = NSTextField(wrappingLabelWithString: waitingText ?? "")
    waiting.alignment = .center
    waiting.textColor = .secondaryLabelColor
    waiting.isHidden = waitingText == nil
    waitingLabel = waiting

    let stack = NSStackView(views: [icon, title, spinner, waiting, quit])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let content = NSView()
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      icon.widthAnchor.constraint(equalToConstant: 64),
      icon.heightAnchor.constraint(equalToConstant: 64),
      title.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
      waiting.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    window.contentView = content
    window.center()
    loading = window
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }

  /// docs/app-runtime.md § "Launching", step 4 - the loading window closes, and the
  /// window's owner is handed the front if the app is still in front. If the person has
  /// gone to another app meanwhile, macOS refuses, rightly, and the window opens behind.
  func windowAppeared(owner: pid_t) async {
    await recording?.windowAppeared(owner: owner)
    closeLoading()
    if NSApp.isActive { bringForward(owner) }
  }

  /// docs/app-runtime.md § "The loading and error windows" - an alert in the loading
  /// window's place, with what happened, Show Log and Quit. It returns once the alert is
  /// dismissed, however it is: Quit, or a quit while it's up. A quit that came before it
  /// could be shown shows nothing, and the launch is a quit.
  ///
  /// The alert's window is shown as an ordinary window, never run modally: a modal loop
  /// started from the main queue keeps the main queue's blocks, the main actor's work and
  /// the quitting signals' handlers from running until it ends, and AppKit doesn't act on
  /// the quit Apple event while an app-modal loop runs
  /// (docs/implementation-notes.md § "The launcher's windows").
  func showError(_ failure: LaunchFailure, log: URL?) async -> Bool {
    await recording?.showError(failure, log: log)
    closeLoading()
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
    closeLoading()
  }

  /// docs/app-runtime.md § "The loading and error windows" - what the launch waits for,
  /// under the spinner, where a core module says so; hidden again once it doesn't.
  func showWaiting(_ text: String?) async {
    await recording?.showWaiting(text)
    waitingText = text
    guard let label = waitingLabel else { return }
    label.stringValue = text ?? ""
    label.isHidden = text == nil
  }

  // MARK: Quitting

  /// docs/app-runtime.md § "Quitting" - Quit in the loading window, closing it, ⌘Q or the
  /// app menu's Quit, the Dock menu's Quit, the quit Apple event, or a quitting signal.
  /// The session ends the launch's processes; the launcher exits once it has.
  func quit(signal: Int32 = SIGTERM) {
    if errorAlert != nil {
      // The launch has ended: a quit only dismisses the error window.
      dismissError()
      return
    }
    guard !quitting else { return }
    quitting = true
    closeLoading()
    guard let session else { return }
    Task { await session.quit(signal: signal) }
  }

  @objc private func quitPressed(_ sender: Any?) {
    quit()
  }

  // MARK: NSApplicationDelegate

  /// The launcher exits by itself once the launch has ended, with its exit status, so a
  /// quit here waits for that rather than letting AppKit end the process.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    quit()
    return .terminateLater
  }

  /// docs/app-runtime.md § "The Dock" - clicked in the Dock: the newest process of the
  /// launch with a window on screen comes forward; with none, the launcher's own window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
    -> Bool
  {
    if let errorAlert {
      // The launch has ended, and its error window is the launcher's own.
      errorAlert.window.makeKeyAndOrderFront(nil)
      return false
    }
    handFront(orOwnWindow: true)
    return false
  }

  /// docs/app-runtime.md § "The Dock" - chosen in ⌘-Tab, as for a click in the Dock.
  func applicationDidBecomeActive(_ notification: Notification) {
    handFront(orOwnWindow: false)
  }

  // MARK: NSWindowDelegate

  /// docs/app-runtime.md § "The loading and error windows" - closing the loading window
  /// quits.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === loading {
      loading = nil
      quit()
    }
    return true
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

  private func closeLoading() {
    guard let window = loading else { return }
    loading = nil
    waitingLabel = nil
    // `close`, not `performClose`: the window's delegate isn't asked, so it doesn't quit.
    window.close()
  }

  /// Hands the front to the newest process of the launch with a window on screen, or
  /// brings the launcher's own window forward when there's none.
  private func handFront(orOwnWindow: Bool) {
    guard let session, errorAlert == nil else { return }
    Task {
      if let owner = await session.newestWindowOwner() {
        if NSApp.isActive { bringForward(owner) }
      } else if orOwnWindow, let loading {
        loading.makeKeyAndOrderFront(nil)
      }
    }
  }

  /// docs/implementation-notes.md § "The launcher's windows" - `activate(from:)` makes the
  /// owner active, its window key, while the launcher is.
  private func bringForward(_ owner: pid_t) {
    NSRunningApplication(processIdentifier: owner)?.activate(from: .current, options: [])
  }

  /// The error window: an alert whose buttons are the launcher's own, as it's never run
  /// modally (an alert's own buttons end its modal loop).
  private func makeErrorAlert(_ failure: LaunchFailure, log: URL?) -> NSAlert {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "\(name) didn't open"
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

  /// docs/app-runtime.md § "The loading and error windows" - Show Log shows the launch's
  /// log in the Finder.
  @objc private func showLog(_ sender: Any?) {
    guard let log else { return }
    NSWorkspace.shared.activateFileViewerSelecting([log])
  }
}
