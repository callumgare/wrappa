import Foundation
import Synchronization
import Testing
import Wrappa

@testable import WrappaCLI

private let step5: JSONValue = [
  "keyword": "RUN", "written": "RUN ./install.sh", "when": "built", "number": 5,
  "stage": "game", "position": 3, "of": 7, "at": ["file": "app.wap", "line": 9],
]

private let started: [String: JSONValue] = ["statement": step5]

private func output(_ line: String) -> [String: JSONValue] {
  ["source": ["statement": step5], "stream": "stdout", "line": .string(line)]
}

/// A statement worked out while planning, in `stage` of `of` steps, at `line`.
private func planned(
  _ written: String, keyword: String, stage: JSONValue = "game", line: Int = 3
) -> JSONValue {
  [
    "keyword": .string(keyword), "written": .string(written), "when": "planned",
    "number": .null, "stage": stage, "position": .null, "of": 7,
    "at": ["file": "app.wap", "line": .number(Double(line))],
  ]
}

/// A plain line, from a labeller that's seen nothing yet.
private func plain(_ kind: BuildEvent.Kind, _ fields: [String: JSONValue]) -> String? {
  var labeller = Labeller()
  return PlainProgress.line(kind, fields, labeller: &labeller)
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
    #expect(plain(.statementStarted, started) == "#5 [game 3/7] RUN ./install.sh")
  }

  @Test func itsOutputFollowsByNumber() {
    #expect(plain(.output, output("hello")) == "#5 | hello")
  }

  @Test func aStartedProcesssOutputIsNamed() {
    let fields: [String: JSONValue] = [
      "source": ["process": "server"], "stream": "stdout", "line": "up",
    ]
    #expect(plain(.output, fields) == "server | up")
  }

  @Test func itEndsWithItsOutcomeAndTime() {
    #expect(
      plain(.statementFinished, ["statement": step5, "outcome": "ran", "duration": 3.24])
        == "#5 ran 3.2s")
    #expect(
      plain(.statementFinished, ["statement": step5, "outcome": "restored", "duration": 0])
        == "#5 restored")
  }

  @Test func aWarningIsWrittenAsLintWritesOne() {
    let fields: [String: JSONValue] = [
      "message": "nothing reads input.edition", "at": ["file": "app.wap", "line": 2],
    ]
    #expect(
      plain(.warning, fields) == "app.wap:2: warning: nothing reads input.edition")
    #expect(
      plain(.warning, ["message": "a lock", "at": .null]) == "warning: a lock")
  }

  /// @see docs/cli.md § "Check ids" - `lint`, `plan` and `build` print problems so, `build`'s
  /// warnings among its progress included
  @Test func aWarningACheckFoundCarriesItsID() {
    let fields: [String: JSONValue] = [
      "message": "--input fullscreen is given, but the target never reads input.fullscreen",
      "check": "unread-input", "at": ["file": "app.wap", "line": 1, "column": 1],
    ]
    #expect(
      plain(.warning, fields)
        == "app.wap:1:1: warning[unread-input]: --input fullscreen is given, but the target "
        + "never reads input.fullscreen")
    // One the build came across as it ran has no id.
    #expect(
      plain(.warning, ["message": "a lock", "check": .null, "at": .null]) == "warning: a lock")
  }

  @Test func aTriggerIsPrintedWithItsData() {
    let fields: [String: JSONValue] = [
      "signal": "phase", "data": ["name": "installing"], "replayed": false,
    ]
    #expect(plain(.trigger, fields) == #"signal phase {"name":"installing"}"#)
  }
}

/// @see docs/cli.md § "Progress" - a statement that isn't a step: dashes for its number and
/// position, each as wide as the step before's; one worked out while planning is one line,
/// with what it decided or came to.
@Suite struct StatementLabelTests {
  @Test func aStatementWorkedOutWhilePlanningIsOneLineWithWhatItDecided() {
    var labeller = Labeller()
    let statement = planned(#"IF ${input.edition} == "standard""#, keyword: "IF")
    #expect(
      PlainProgress.line(.statementStarted, ["statement": statement], labeller: &labeller) == nil)
    let fields: [String: JSONValue] = [
      "statement": statement, "outcome": "planned", "decided": "taken", "result": .null,
    ]
    #expect(
      PlainProgress.line(.statementFinished, fields, labeller: &labeller)
        == #"#- [game -/7] IF ${input.edition} == "standard"  taken"#)
  }

  @Test func aValueShowsWhatItCameTo() {
    let fields: [String: JSONValue] = [
      "statement": planned("INPUT edition --default=standard", keyword: "INPUT"),
      "outcome": "planned", "decided": .null, "result": "standard",
    ]
    #expect(
      plain(.statementFinished, fields)
        == #"#- [game -/7] INPUT edition --default=standard  "standard""#)
  }

  @Test func dashesAreAsWideAsTheStepBefore() {
    var labeller = Labeller()
    let step: JSONValue = [
      "keyword": "RUN", "written": "RUN make", "when": "built", "number": 12, "stage": "game",
      "position": 10, "of": 14, "at": ["file": "app.wap", "line": 20],
    ]
    #expect(labeller.label(StatementRef(step)!) == "#12 [game 10/14]")
    #expect(labeller.label(StatementRef(planned("APP", keyword: "APP"))!) == "#-- [game --/7]")
    // Positions count a stage's steps: one with none yet has one dash.
    #expect(
      labeller.label(StatementRef(planned("CONST x = 1", keyword: "CONST", stage: "other"))!)
        == "#-- [other -/7]")
  }

  @Test func oneDashBeforeAnyStep() {
    var labeller = Labeller()
    #expect(
      labeller.label(StatementRef(planned("APP", keyword: "APP", stage: .null))!) == "#- [-/7]")
  }

  @Test func aMountsOutputIsLabelledWithDashes() {
    let mount: JSONValue = [
      "keyword": "MOUNT", "written": "MOUNT type=bind,source=a,target=b", "when": "built",
      "number": .null, "stage": .null, "position": .null, "of": 3,
      "at": ["file": "app.wap", "line": 4],
    ]
    let fields: [String: JSONValue] = [
      "source": ["statement": mount], "stream": "stdout", "line": "placed",
    ]
    #expect(plain(.output, fields) == "#- | placed")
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
    let (view, printed) = view([(.statementStarted, started)] + lines)
    #expect(printed.isEmpty)
    let shown = view.lines(at: start.addingTimeInterval(3.2), width: 60, height: 40)
    #expect(shown.first == "[+] Building 3.2s")
    #expect(shown[1].hasPrefix("=> #5 [game 3/7] RUN ./install.sh"))
    #expect(shown[1].hasSuffix(" 3.2s"))
    #expect(Array(shown.dropFirst(2)) == (3...8).map { "=> => # line \($0)" })
  }

  @Test func aStepThatEndsLeavesTheViewAsALine() {
    let (view, printed) = view([
      (.statementStarted, started), (.output, output("hi")),
      (.statementFinished, ["statement": step5, "outcome": "ran", "duration": 1.5]),
    ])
    #expect(printed == ["=> #5 [game 3/7] RUN ./install.sh  ran 1.5s"])
    #expect(view.lines(at: start, width: 80, height: 24) == ["[+] Building 0.0s"])
  }

  @Test func aStatementWorkedOutWhilePlanningGoesAboveTheView() {
    let statement = planned("APP --name=Game", keyword: "APP")
    let (view, printed) = view([
      (.statementStarted, ["statement": statement]),
      (.statementFinished, ["statement": statement, "outcome": "planned", "decided": .null]),
    ])
    #expect(printed == ["=> #- [game -/7] APP --name=Game"])
    #expect(view.lines(at: start, width: 80, height: 24) == ["[+] Building 0.0s"])
  }

  @Test func aWarningIsPrintedAboveTheView() {
    let (_, printed) = view([
      (.warning, ["message": "careful", "at": ["file": "app.wap", "line": 4]])
    ])
    #expect(printed == ["app.wap:4: warning: careful"])
  }

  @Test func aDownloadsProgressIsShownBeneathItsStep() {
    let (view, _) = view([
      (.statementStarted, started),
      (.downloadProgress, ["url": "https://example.com/a.zip", "received": 1000, "total": 2000]),
    ])
    let shown = view.lines(at: start, width: 120, height: 24)
    #expect(shown.last?.hasPrefix("=> => downloading https://example.com/a.zip: ") == true)
  }

  @Test func theEndGivesWayToWhereTheAppWasPut() {
    let (view, printed) = view([
      (.statementStarted, started),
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
    let (view, _) = view([(.statementStarted, started)] + many)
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

/// @see docs/cli.md § "Progress" - `tty` colours each statement as written, and nothing
/// else.
@Suite struct TTYColourTests {
  let start = Date(timeIntervalSinceReferenceDate: 1000)
  let blue = "\u{1B}[1;34m"
  let reset = "\u{1B}[0m"

  func coloured(_ events: [(BuildEvent.Kind, [String: JSONValue])]) -> (TTYView, [String]) {
    var view = TTYView()
    view.colour = true
    var printed: [String] = []
    for (kind, fields) in [(.buildStarted, [:])] + events {
      printed += view.apply(kind, fields, at: start)
    }
    return (view, printed)
  }

  @Test func aRunningStepsStatementIsColouredAndNotItsLabelOrTime() {
    let (view, _) = coloured([(.statementStarted, started), (.output, output("RUN x"))])
    let shown = view.lines(at: start.addingTimeInterval(3.2), width: 60, height: 40)
    #expect(shown[1].hasPrefix("=> #5 [game 3/7] \(blue)RUN\(reset) ./install.sh "))
    #expect(shown[1].hasSuffix(" 3.2s"))
    // A step's output is never coloured.
    #expect(shown[2] == "=> => # RUN x")
  }

  @Test func aFinishedStepsLineColoursItsStatementAlone() {
    let (_, printed) = coloured([
      (.statementStarted, started),
      (.statementFinished, ["statement": step5, "outcome": "ran", "duration": 1.5]),
    ])
    #expect(printed == ["=> #5 [game 3/7] \(blue)RUN\(reset) ./install.sh  ran 1.5s"])
  }

  @Test func anInstantStatementsDecisionIsNotColoured() {
    let statement = planned("IF true", keyword: "IF")
    let (_, printed) = coloured([
      (.statementStarted, ["statement": statement]),
      (.statementFinished, ["statement": statement, "outcome": "planned", "decided": "taken"]),
    ])
    #expect(printed == ["=> #- [game -/7] \(blue)IF\(reset) \u{1B}[33mtrue\(reset)  taken"])
  }

  @Test func aMountsLineIsColoured() {
    let mount: JSONValue = [
      "keyword": "MOUNT", "written": "MOUNT --type=bind a b", "when": "built", "number": .null,
      "stage": "game", "position": .null, "of": 7, "at": ["file": "app.wap", "line": 4],
    ]
    let (view, _) = coloured([(.statementStarted, ["statement": mount])])
    let shown = view.lines(at: start, width: 80, height: 24)
    #expect(shown[1].contains("\(blue)MOUNT\(reset) \u{1B}[36m--type=\(reset)bind a b"))
  }

  @Test func aLineIsCutByWhatsShownNotItsEscapes() {
    let long: JSONValue = [
      "keyword": "RUN", "written": .string("RUN " + String(repeating: "x", count: 100)),
      "when": "built", "number": 5, "stage": "game", "position": 3, "of": 7,
      "at": ["file": "app.wap", "line": 9],
    ]
    let (view, _) = coloured([(.statementStarted, ["statement": long])])
    let line = view.lines(at: start, width: 40, height: 24)[1]
    let shown = TTYView.cleaned(line)
    #expect(shown.count == 39)
    #expect(shown.hasPrefix("=> #5 [game 3/7] RUN xx"))
    #expect(line.contains("\(blue)RUN\(reset)"))
  }

  @Test func aColourCutThroughEndsWhereTheLineIsCut() {
    let line = Styled("RUN abc", colours: [.init(start: 0, length: 7, code: "32")])
    #expect(line.cut(to: 4).drawn(colour: true) == "\u{1B}[32mRUN\u{1B}[0m…")
  }

  /// @see docs/wrapp/syntax.md § "Places in a file"
  @Test func aStatementsColoursFallOnItsScalars() {
    let line = Styled.statement("ADD e\u{301}🎮 /a # n")
    #expect(line.drawn(colour: true).hasSuffix("e\u{301}🎮 /a \u{1B}[90m# n\u{1B}[0m"))
    let cut = Styled("e\u{301}ab", colours: [.init(start: 0, length: 4, code: "32")]).cut(to: 2)
    #expect(cut.drawn(colour: true) == "\u{1B}[32me\u{301}\u{1B}[0m…")
  }

  @Test func noColourWithoutIt() {
    var view = TTYView()
    _ = view.apply(.buildStarted, [:], at: start)
    _ = view.apply(.statementStarted, started, at: start)
    #expect(!view.lines(at: start, width: 80, height: 24).joined().contains("\u{1B}"))
  }

  @Test func noColourWithNoColourOrADumbTerminal() {
    #expect(Styled.enabled(["TERM": "xterm-256color"]))
    #expect(Styled.enabled(["NO_COLOR": ""]))
    #expect(!Styled.enabled(["NO_COLOR": "1"]))
    #expect(!Styled.enabled(["TERM": "dumb"]))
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
    progress.apply(.statementStarted, started, at: now)
    progress.draw()
    progress.apply(
      .statementFinished, ["statement": step5, "outcome": "ran", "duration": 1], at: now)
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
