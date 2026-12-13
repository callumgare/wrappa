import Foundation
import Synchronization
import Testing
import Wrappa

@testable import WrappaCLI

private let step5: JSONValue = [
  "number": 5, "stage": "game", "position": 3, "of": 7, "keyword": "RUN",
  "at": ["file": "Wrappfile", "line": 9],
]

private let started: [String: JSONValue] = ["step": step5, "text": "RUN ./install.sh"]

private func output(_ line: String) -> [String: JSONValue] {
  ["source": ["step": step5], "stream": "stdout", "line": .string(line)]
}

/// @see docs/cli.md § "Progress"
@Suite struct ProgressModeTests {
  @Test func autoIsTTYOnATerminal() {
    #expect(ProgressMode.auto.resolved(stderrIsTerminal: true, term: "xterm-256color") == .tty)
  }

  @Test func autoIsPlainOffATerminal() {
    #expect(ProgressMode.auto.resolved(stderrIsTerminal: false, term: "xterm") == .plain)
  }

  @Test func autoIsPlainOnADumbTerminal() {
    #expect(ProgressMode.auto.resolved(stderrIsTerminal: true, term: "dumb") == .plain)
  }

  @Test(arguments: [ProgressMode.plain, .tty, .quiet, .none, .json])
  func aModeGivenIsKept(mode: ProgressMode) {
    #expect(mode.resolved(stderrIsTerminal: false, term: nil) == mode)
    #expect(mode.resolved(stderrIsTerminal: true, term: "xterm") == mode)
  }

  @Test func quietAndNoneAskForNoOutput() {
    #expect(!ProgressMode.quiet.showsOutput)
    #expect(!ProgressMode.none.showsOutput)
    #expect(ProgressMode.plain.showsOutput && ProgressMode.tty.showsOutput)
  }
}

/// @see docs/cli.md § "Progress" - `plain`: a step as Docker names one, its lines as
/// `#5 | …`, its end as `#5 ran 3.2s`, a warning as `lint` writes one.
@Suite struct PlainProgressTests {
  @Test func aStepStartsNamedAsDockerNamesOne() {
    #expect(PlainProgress.line(.stepStarted, started) == "#5 [game 3/7] RUN ./install.sh")
  }

  @Test func itsOutputFollowsByNumber() {
    #expect(PlainProgress.line(.output, output("hello")) == "#5 | hello")
  }

  @Test func aStartedProcesssOutputIsNamed() {
    let fields: [String: JSONValue] = [
      "source": ["process": "server"], "stream": "stdout", "line": "up",
    ]
    #expect(PlainProgress.line(.output, fields) == "server | up")
  }

  @Test func itEndsWithItsOutcomeAndTime() {
    #expect(
      PlainProgress.line(.stepFinished, ["step": step5, "outcome": "ran", "duration": 3.24])
        == "#5 ran 3.2s")
    #expect(
      PlainProgress.line(.stepFinished, ["step": step5, "outcome": "restored", "duration": 0])
        == "#5 restored")
  }

  @Test func aWarningIsWrittenAsLintWritesOne() {
    let fields: [String: JSONValue] = [
      "message": "nothing reads input.edition", "at": ["file": "Wrappfile", "line": 2],
    ]
    #expect(
      PlainProgress.line(.warning, fields) == "Wrappfile:2: warning: nothing reads input.edition")
    #expect(
      PlainProgress.line(.warning, ["message": "a lock", "at": .null]) == "warning: a lock")
  }

  @Test func aTriggerIsPrintedWithItsData() {
    let fields: [String: JSONValue] = [
      "signal": "phase", "data": ["name": "installing"], "replayed": false,
    ]
    #expect(PlainProgress.line(.trigger, fields) == #"signal phase {"name":"installing"}"#)
  }
}

/// @see docs/cli.md § "Progress" - `tty`: a view redrawn in place.
@Suite struct TTYViewTests {
  let start = Date(timeIntervalSinceReferenceDate: 1000)

  func view(_ events: [(BuildEvent.Kind, [String: JSONValue])]) -> (TTYView, [String]) {
    var view = TTYView()
    var printed: [String] = []
    for (kind, fields) in [(.buildStarted, [:])] + events {
      printed += view.apply(kind, fields, at: start)
    }
    return (view, printed)
  }

  @Test func showsEachRunningStepWithItsTimeAndLastLines() {
    let lines = (1...8).map { (BuildEvent.Kind.output, output("line \($0)")) }
    let (view, printed) = view([(.stepStarted, started)] + lines)
    #expect(printed.isEmpty)
    let shown = view.lines(at: start.addingTimeInterval(3.2), width: 60, height: 40)
    #expect(shown.first == "[+] Building 3.2s")
    #expect(shown[1].hasPrefix("=> #5 [game 3/7] RUN ./install.sh"))
    #expect(shown[1].hasSuffix(" 3.2s"))
    #expect(Array(shown.dropFirst(2)) == (3...8).map { "=> => # line \($0)" })
  }

  @Test func aStepThatEndsLeavesTheViewAsALine() {
    let (view, printed) = view([
      (.stepStarted, started), (.output, output("hi")),
      (.stepFinished, ["step": step5, "outcome": "ran", "duration": 1.5]),
    ])
    #expect(printed == ["=> #5 [game 3/7] RUN ./install.sh  ran 1.5s"])
    #expect(view.lines(at: start, width: 80, height: 24) == ["[+] Building 0.0s"])
  }

  @Test func aWarningIsPrintedAboveTheView() {
    let (_, printed) = view([
      (.warning, ["message": "careful", "at": ["file": "Wrappfile", "line": 4]])
    ])
    #expect(printed == ["Wrappfile:4: warning: careful"])
  }

  @Test func aDownloadsProgressIsShownBeneathItsStep() {
    let (view, _) = view([
      (.stepStarted, started),
      (.downloadProgress, ["url": "https://example.com/a.zip", "received": 1000, "total": 2000]),
    ])
    let shown = view.lines(at: start, width: 120, height: 24)
    #expect(shown.last?.hasPrefix("=> => downloading https://example.com/a.zip: ") == true)
  }

  @Test func theEndGivesWayToWhereTheAppWasPut() {
    let (view, printed) = view([
      (.stepStarted, started),
      (.installed, ["path": "/Apps/Game.app", "replaced": false]),
      (.buildFinished, ["outcome": "succeeded", "duration": 12.34]),
    ])
    #expect(printed == ["Built /Apps/Game.app in 12.3s"])
    #expect(view.lines(at: start, width: 80, height: 24).isEmpty)
  }

  @Test func aFailedBuildSaysSo() {
    let (_, printed) = view([(.buildFinished, ["outcome": "failed", "duration": 2])])
    #expect(printed == ["Build failed after 2.0s"])
  }

  @Test func linesFitTheTerminal() {
    let long = String(repeating: "x", count: 200)
    let many = (1...6).map { (BuildEvent.Kind.output, output("\(long) \($0)")) }
    let (view, _) = view([(.stepStarted, started)] + many)
    let shown = view.lines(at: start, width: 40, height: 5)
    #expect(shown.count == 4)
    #expect(shown.first == "[+] Building 0.0s")
    #expect(shown.allSatisfy { $0.count <= 39 })
  }

  @Test func outputIsCleanedOfEscapesAndControls() {
    #expect(TTYView.cleaned("\u{1B}[31mred\u{1B}[0m\tand\r") == "red  and")
    #expect(TTYView.cleaned("\u{1B}]0;title\u{07}text") == "text")
  }
}

/// @see docs/cli.md § "Progress" - `tty` redraws its view in place.
@Suite struct TTYProgressTests {
  @Test func eachDrawGoesBackOverTheLastAndTheEndClearsIt() async throws {
    let written = Mutex<[String]>([])
    let progress = TTYProgress(
      write: { text in written.withLock { $0.append(text) } }, size: { (80, 24) }, tick: nil)
    let now = Date()
    progress.apply(.buildStarted, [:], at: now)
    progress.apply(.stepStarted, started, at: now)
    progress.draw()
    progress.apply(.stepFinished, ["step": step5, "outcome": "ran", "duration": 1], at: now)
    progress.draw()
    progress.apply(.buildFinished, ["outcome": "succeeded", "duration": 1], at: now)
    await progress.finish()
    let last = written.withLock { $0 }
    try #require(last.count == 3)
    // The first draws the view from where the cursor is: the header and the step.
    #expect(last[0].hasPrefix("[+] Building "))
    #expect(last[0].split(separator: "\n").count == 2)
    #expect(last[0].contains("\n=> #5 [game 3/7] RUN ./install.sh "))
    // Two rows drawn: the header and the step.
    #expect(last[1].hasPrefix("\u{1B}[2A\r\u{1B}[J=> #5 [game 3/7] RUN ./install.sh  ran 1.0s\n"))
    #expect(last[2] == "\u{1B}[1A\r\u{1B}[JBuilt in 1.0s\n")
  }
}
