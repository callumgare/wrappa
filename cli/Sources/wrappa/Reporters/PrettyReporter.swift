import Dispatch
import Foundation
import Synchronization
import Wrappa

/// `--reporter pretty`: the table, its finished rows written once and its live rows redrawn
/// in place, on a terminal (docs/cli/build.md § "Reporters"). What it draws is `PrettyScreen`'s;
/// this writes it, a frame each tick: at most 20 a second, so a burst of events is drawn
/// once, and often enough for the spinner to turn.
final class PrettyReporter: BuildReporter {
  /// A frame's interval: at most 20 a second.
  static let frameInterval: Duration = .milliseconds(50)
  /// The size drawn at when the output isn't a terminal and none is given.
  static let fallbackSize = (width: 80, height: 24)

  private struct State {
    var screen: PrettyScreen
    /// Whether a ticker is running: from an event until a frame leaves nothing live.
    var ticking = false
    /// Set once `finish` starts: no ticker starts after it.
    var finishing = false
    var done = false
  }

  private let state: Mutex<State>
  private let output: ReporterOutput
  private let clock: @Sendable () -> Date
  private let fixedWidth: Int?
  private let fixedHeight: Int?
  private let tick: Duration?
  private let ticker = Mutex<Task<Void, Never>?>(nil)
  private let resizes = Mutex<(any DispatchSourceSignal)?>(nil)

  /// - Parameters:
  ///   - clock: the time the rows are drawn at (their spinners and running times): now, or
  ///     a replay's own.
  ///   - width, height: the terminal's size, over what the output says.
  ///   - tick: how often a frame is drawn; nil for only when `draw` is called (tests).
  init(
    settings: ReporterSettings, output: ReporterOutput,
    clock: @escaping @Sendable () -> Date = { Date() }, width: Int? = nil, height: Int? = nil,
    tick: Duration? = PrettyReporter.frameInterval
  ) {
    self.output = output
    self.clock = clock
    fixedWidth = width
    fixedHeight = height
    self.tick = tick
    let size = output.size() ?? Self.fallbackSize
    state = Mutex(
      State(
        screen: PrettyScreen(
          table: BuildTable(options: settings.tableOptions(.pretty)), width: width ?? size.width,
          height: height ?? size.height, colour: settings.colour, ascii: settings.ascii)))
  }

  func event(_ event: JSONValue) {
    let start = state.withLock { state in
      guard !state.done, !state.finishing else { return false }
      state.screen.apply(event)
      guard tick != nil, !state.ticking else { return false }
      state.ticking = true
      return true
    }
    if start { startTicking() }
  }

  /// Draws a frame, if the screen changed since the last.
  func draw() {
    state.withLock { draw(&$0) }
  }

  private func draw(_ state: inout State) {
    guard !state.done, let bytes = state.screen.frame(at: clock()) else { return }
    // Noted before it's hidden, so a crash while it's written still shows it.
    if state.screen.region.cursorHidden, let descriptor = output.descriptor {
      TerminalCursor.hidden(on: descriptor)
    }
    output.write(bytes)
  }

  /// Draws a tick's frame. False when nothing is left moving, and the ticker stops until
  /// the next event.
  private func tickFrame() -> Bool {
    state.withLock { state in
      draw(&state)
      guard !state.done, !state.finishing, state.screen.isLive else {
        state.ticking = false
        return false
      }
      return true
    }
  }

  /// Draws the live rows at the terminal's new size (docs/cli/build.md § "The table's layout").
  func resized() {
    guard let size = output.size() else { return }
    state.withLock { state in
      state.screen.resize(
        width: fixedWidth ?? size.width, height: fixedHeight ?? size.height)
    }
    draw()
  }

  func finish() async {
    state.withLock { $0.finishing = true }
    let task = ticker.withLock { task in
      defer { task = nil }
      return task
    }
    task?.cancel()
    await task?.value
    resizes.withLock { source in
      source?.cancel()
      source = nil
    }
    state.withLock { state in
      guard !state.done else { return }
      state.done = true
      let bytes = state.screen.end(at: clock())
      if !bytes.isEmpty { output.write(bytes) }
      TerminalCursor.shown()
    }
  }

  /// Clears the live rows and stops drawing, for a line the CLI writes as it ends at once
  /// (docs/cli/build.md § "Stopping a build"). False when a frame is being drawn and they couldn't
  /// be cleared, as the CLI won't wait for it.
  func abandon() -> Bool {
    let cleared: Void? = state.withLockIfAvailable { state in
      guard !state.done else { return }
      state.done = true
      let bytes = state.screen.clear()
      if !bytes.isEmpty { output.write(bytes) }
      TerminalCursor.shown()
    }
    return cleared != nil
  }

  /// Starts a ticker: a frame each tick while anything on the screen moves.
  private func startTicking() {
    guard let tick else { return }
    watchResizes()
    ticker.withLock { task in
      task = Task { [weak self] in
        while !Task.isCancelled {
          guard let self, self.tickFrame() else { return }
          try? await Task.sleep(for: tick)
        }
      }
    }
  }

  /// Redraws on `SIGWINCH`, the terminal resized.
  private func watchResizes() {
    resizes.withLock { source in
      guard source == nil, output.descriptor != nil else { return }
      // Its default action is to ignore it; the source sees it either way.
      signal(SIGWINCH, SIG_IGN)
      let watching = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .global())
      watching.setEventHandler { [weak self] in self?.resized() }
      watching.resume()
      source = watching
    }
  }
}
