import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// The golden scenarios built for real: `RealBuilds/beneath-a-steel-sky/` is the gallery's
/// Beneath a Steel Sky as docs/formats/plan.md § "An example" builds it, made to build
/// with no network (ScummVM and the game are folders beside it, not downloads, and its
/// module's `RUN` lists the fonts rather than running `fc-cache`). Each scenario builds it
/// through `wrappa build --reporter json`, once or several times in one cache, the last
/// build's events kept with a fixed clock (`normalized`), then:
///
/// - the events fit the schema and keep the stream's rules, as the hand-written ones must;
/// - they tell the scenario's story as its hand-written stream (`Golden/<scenario>`) does:
///   how the build ended, how its statements ended, why its steps ran, where its layers
///   were restored, and what else it reported (`Story`);
/// - they draw the table their checked-in copy (`Golden/real-<scenario>.events.jsonl`) does,
///   which `BuildTableGoldenTests` draws at every detail level like the hand-written ones.
///
/// `WRAPPA_RECORD_GOLDEN=1` writes the checked-in copies afresh, to be read before they're
/// kept. The hand-written streams stay: they're the spec's own build of the example, whose
/// downloads a test can't make.
/// @see docs/cli/build.md § "Progress"
/// @see docs/formats/events.md § "The builder's events"
@Suite struct RealBuildGoldenTests {
  static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "RealBuilds/beneath-a-steel-sky", directoryHint: .isDirectory)

  /// Where the events' paths are moved to, so they read as the hand-written streams'.
  static let home = "/Users/you"

  /// One build of a scenario: what's changed in the folder before it, and its arguments
  /// besides the usual ones.
  struct Build: Sendable {
    var change: @Sendable (URL) throws -> Void = { _ in }
    var arguments: [String] = []
    /// Its arguments in place of the usual `--allow-path .`.
    var allowing: [String] = ["--allow-path", "."]
    /// A line of output that, once the build writes it, has it sent `SIGINT`.
    var interruptAt: String?
  }

  struct Scenario: Sendable, CustomTestStringConvertible {
    var name: String
    var builds: [Build]
    /// The kinds of event, besides statements', whose presence it compares with the
    /// hand-written stream's.
    var compared: Set<String> = Story.usual
    var testDescription: String { name }
  }

  static let scenarios: [Scenario] = [
    Scenario(name: "first-build", builds: [Build()]),
    Scenario(name: "nothing-changed", builds: [Build(), Build()]),
    Scenario(
      name: "icon-changed",
      builds: [Build(), Build(change: { try append("icns cd, redrawn\n", to: $0, "icon.icns") })]),
    Scenario(
      name: "version-changed",
      builds: [
        Build(),
        Build(change: { folder in
          try FileManager.default.moveItem(
            at: folder.appending(path: "scummvm-2026.4.0"),
            to: folder.appending(path: "scummvm-2026.5.0"))
          try replace("2026.4.0", with: "2026.5.0", in: folder, "app.wap")
        }),
      ]),
    Scenario(
      name: "patch-added",
      builds: [Build(arguments: ["--input", #"patches=["subtitles", "music-fix"]"#]), Build()]),
    Scenario(
      name: "step-fails",
      builds: [
        Build(),
        Build(change: { folder in
          try failingDiff(hunks: 1).write(
            to: folder.appending(path: "patches/widescreen.diff"), atomically: true,
            encoding: .utf8)
        }),
      ]),
    Scenario(
      name: "long-failure",
      builds: [
        Build(),
        Build(change: { folder in
          try failingDiff(hunks: 240).write(
            to: folder.appending(path: "patches/widescreen.diff"), atomically: true,
            encoding: .utf8)
        }),
      ],
      // The hand-written build fails at its first step, before any trigger or layer kept.
      compared: []),
    Scenario(name: "planning-fails", builds: [Build(allowing: [])]),
    Scenario(
      name: "cancelled-during-step",
      builds: [
        Build(),
        Build(
          change: { folder in
            try append("icns cd, redrawn\n", to: folder, "icon.icns")
            try replace(
              "RUN ls Resources/fonts", with: "RUN echo started && /bin/sleep \(sleepTag)",
              in: folder, "modules/fonts.wap")
          }, interruptAt: #""line":"started""#),
      ],
      // The hand-written build is cancelled before any trigger or layer kept; this one's
      // earlier steps run, and trigger, first.
      compared: []),
  ]

  // MARK: The tests

  @Test(arguments: scenarios)
  func theRealBuildTellsItsStoryAndDrawsAsItsGolden(_ scenario: Scenario) async throws {
    let events = try await Self.build(scenario)
    try #require(events.last?["kind"] == "build-finished", "\(events.count) events")
    // As the hand-written streams must: GoldenEventsTests' two checks.
    let schema = try EventsSchema.load()
    for (index, event) in events.enumerated() {
      if let problem = schema.problem(with: event) {
        Issue.record("event \(index + 1): \(problem)")
      }
    }
    for problem in EventStreamCheck.problems(of: events) { Issue.record("\(problem)") }
    let handWritten = try GoldenEventsTests.events("\(scenario.name).events.jsonl")
    #expect(
      Story(events, comparing: scenario.compared)
        == Story(handWritten, comparing: scenario.compared))
    let file = GoldenEventsTests.golden.appending(path: "real-\(scenario.name).events.jsonl")
    if ProcessInfo.processInfo.environment["WRAPPA_RECORD_GOLDEN"] == "1" {
      try (events.map(\.jsonText).joined(separator: "\n") + "\n").write(
        to: file, atomically: true, encoding: .utf8)
      return
    }
    let golden = try GoldenEventsTests.events("real-\(scenario.name).events.jsonl")
    for (reporter, detail, drawing) in [
      (BuildTable.Reporter.plain, BuildTable.Detail.full, TableDrawing()),
      (.pretty, .compact, TableDrawing(width: 140, colour: true)),
    ] {
      let drawn = BuildTableGoldenTests.drawn(events, reporter, detail, drawing)
      #expect(
        drawn == BuildTableGoldenTests.drawn(golden, reporter, detail, drawing),
        "\(scenario.name), \(detail): rerun with WRAPPA_RECORD_GOLDEN=1 and read the difference")
    }
  }

  // MARK: Building

  /// The scenario's builds, in a folder of its own, its last build's events normalized.
  static func build(_ scenario: Scenario) async throws -> [JSONValue] {
    let temporary = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-real-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    defer { removeFolder(temporary) }
    let base = URL(fileURLWithPath: realPath(temporary), isDirectory: true)
    let folder = base.appending(path: "beneath-a-steel-sky", directoryHint: .isDirectory)
    try FileManager.default.copyItem(at: source, to: folder)
    let root = base.appending(path: "root", directoryHint: .isDirectory)
    let app = base.appending(path: "Games/Beneath a Steel Sky.app").path(percentEncoded: false)
    // Whatever happened, the sleep a cancelled build should have stopped isn't left. Only
    // the scenario that sleeps looks: the others run beside it.
    let interrupts = scenario.builds.contains { $0.interruptAt != nil }
    defer { if interrupts { for pid in sleeps(tagged: sleepTag) { kill(pid, SIGKILL) } } }
    var output = ""
    for build in scenario.builds {
      try build.change(folder)
      var interrupt: (@Sendable (String) -> Bool)?
      if let line = build.interruptAt { interrupt = { $0.contains(line) } }
      let ran = try await runWrappa(
        [
          "build", "app.wap", "--target", "game", "--input", "edition=cd", "--out", app,
          "--reporter", "json",
        ] + build.allowing + build.arguments, in: folder, root: root,
        interruptWhen: interrupt)
      output = ran.errorOutput
    }
    if interrupts {
      #expect(sleeps(tagged: sleepTag).isEmpty, "a cancelled build left its step's process")
    }
    let events = output.split(separator: "\n").compactMap { line -> JSONValue? in
      guard line.hasPrefix("{") else { return nil }
      return try? JSONValue(json: String(line))
    }
    // Its paths with /private and without: the events may have either.
    let paths = Set(
      [base.path(percentEncoded: false), temporary.path(percentEncoded: false)].map {
        $0.hasSuffix("/") ? String($0.dropLast()) : $0
      })
    let prefixes = paths.map { $0.hasPrefix("/private/") ? $0 : "/private" + $0 } + paths
    return normalized(events, moving: prefixes)
  }

  /// The cancelled step's sleep, by its argument, which nothing else sleeps for.
  static let sleepTag = "86399.25"

  static func append(_ text: String, to folder: URL, _ path: String) throws {
    let file = folder.appending(path: path)
    try (String(contentsOf: file, encoding: .utf8) + text).write(
      to: file, atomically: true, encoding: .utf8)
  }

  static func replace(_ old: String, with new: String, in folder: URL, _ path: String) throws {
    let file = folder.appending(path: path)
    try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: old, with: new)
      .write(to: file, atomically: true, encoding: .utf8)
  }

  /// A diff of `hunks` hunks, none of which applies to `sky.dnr`: `patch` says so of each.
  static func failingDiff(hunks: Int) -> String {
    var text = "--- a/sky.dnr\n+++ b/sky.dnr\n"
    for hunk in 0..<hunks {
      let line = hunk * 10 + 1
      text += "@@ -\(line),1 +\(line),1 @@\n-width = \(hunk)\n+width = \(hunk + 1)\n"
    }
    return text
  }

  // MARK: A fixed clock

  /// The events as if built on one Mac at one time: event `n` at 10:42:00 and `n` tenths of
  /// a second; every duration a tenth (the build's, the whole; a restored step's 0); the
  /// folder built in moved
  /// to `/Users/you`; ids, revisions and layer keys zeroes; sizes and space fixed.
  static func normalized(_ events: [JSONValue], moving prefixes: [String]) -> [JSONValue] {
    let start = Date(timeIntervalSince1970: 1_797_637_320)  // 2026-12-19T10:42:00+11:00
    return events.enumerated().map { index, event in
      guard case .object(var fields) = normalized(event, prefixes) else { return event }
      fields["build"] = "6f1c2e0a-8d4b-4c1e-9a7f-2b3c4d5e6f70"
      fields["time"] = .string(
        start.addingTimeInterval(Double(index) / 10).formatted(
          Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
      // A restored step's 0 is kept.
      if let duration = fields["duration"]?.numberValue, duration > 0 {
        fields["duration"] =
          fields["kind"] == "build-finished" ? .number(Double(events.count) / 10) : .number(0.1)
      }
      if fields["kind"] == "build-started" {
        fields["wrappa"] = ["version": "0.4.0", "revision": "3f9ac21e"]
      }
      return .object(fields)
    }
  }

  private static func normalized(_ value: JSONValue, _ prefixes: [String]) -> JSONValue {
    switch value {
    case .string(let text):
      var text = text
      for prefix in prefixes { text = text.replacingOccurrences(of: prefix, with: home) }
      if text.count >= 16, text.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) {
        text = String(repeating: "0", count: text.count)
      }
      return .string(text)
    case .array(let items):
      return .array(items.map { normalized($0, prefixes) })
    case .object(let fields):
      var result: [String: JSONValue] = [:]
      for (key, field) in fields {
        switch key {
        case "size", "at-least", "free": result[key] = .number(1_000_000)
        case "volume": result[key] = "Macintosh HD"
        default: result[key] = normalized(field, prefixes)
        }
      }
      return .object(result)
    default:
      return value
    }
  }
}

/// What a scenario's stream says happened, to compare a real build's with its hand-written
/// stream's: how the build ended, how its statements ended, why its steps ran, whether any
/// statement was unchanged, where each layer was restored, and which of the compared kinds
/// of event it reported.
struct Story: Equatable, CustomStringConvertible {
  static let usual: Set<String> = [
    "signal-triggered", "layer-keeping-started", "signing-started", "installing-started",
  ]

  var outcome: String?
  var error: String?
  var ended: Set<String>
  var reasons: Set<String>
  var unchanged: Bool
  /// For each layer restored, in order, how many stages were open as it started: a stage's
  /// own layer is restored before its `STAGE` is reached, a deeper one partway through it.
  /// docs/formats/events.md § "Runs reached and ended"
  var restoresInStages: [Int]
  var kinds: Set<String>

  init(_ events: [JSONValue], comparing compared: Set<String>) {
    let finished = events.last { $0["kind"] == "build-finished" }
    outcome = finished?["outcome"]?.stringValue
    error = finished?["error"]?["code"]?.stringValue
    ended = Set(
      events.filter { $0["kind"] == "statement-ended" }.compactMap { $0["outcome"]?.stringValue })
    reasons = Set(events.compactMap { $0["cache-miss-reason"]?["kind"]?.stringValue })
    unchanged = events.contains { $0["kind"] == "statement-reached" && $0["unchanged"] == true }
    let stages = Set(
      (events.first { $0["kind"] == "build-planned" }?["plan"]?["run-order"]?.arrayValue ?? [])
        .filter { $0["stage"] != nil }.compactMap { $0["run"]?.intValue })
    var open: [Int] = []
    restoresInStages = []
    for event in events {
      switch event["kind"]?.stringValue {
      case "statement-reached" where event["ends"] == true:
        if let run = event["run"]?.intValue { open.append(run) }
      case "statement-ended":
        open.removeAll { $0 == event["run"]?.intValue }
      case "layer-restoring-started":
        restoresInStages.append(open.filter(stages.contains).count)
      default: break
      }
    }
    kinds = Set(events.compactMap { $0["kind"]?.stringValue }).intersection(compared)
  }

  var description: String {
    "\(outcome ?? "-") \(error ?? "-"), ended \(ended.sorted()), reasons \(reasons.sorted()), "
      + "unchanged \(unchanged), restores in stages \(restoresInStages), "
      + "kinds \(kinds.sorted())"
  }
}
