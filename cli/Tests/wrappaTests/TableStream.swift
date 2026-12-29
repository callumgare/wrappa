import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// A small build's events, written in a test: a plan of statements and runs, then the events
/// after it, each a second after the last unless given a time.
struct TableStream {
  var statements: [JSONValue] = []
  var runs: [JSONValue] = []
  var warnings: [JSONValue] = []
  var signals: [JSONValue] = []
  var target: String? = "game"
  var inputs: [String: JSONValue] = [:]
  var events: [JSONValue] = []
  var clock: Double = 0

  /// A statement: its instruction (or a registered one's keyword, with the `REGISTER` that
  /// registered it), its chunks' `display`, its `${…}` and path spans by chunk.
  mutating func statement(
    _ id: Int, _ instruction: String, _ displays: [String], spans: [[(Int, Int, String)]] = [],
    bodies: [[Int]?]? = nil, registeredBy: Int? = nil, line: Int? = nil, file: String = "app.wap",
    registers: JSONValue? = nil
  ) {
    var content: [JSONValue] = []
    for (index, display) in displays.enumerated() {
      var chunk: [String: JSONValue] = [
        "text": .string(display), "display": .string(display),
        "at": ["file": .string(file), "line": .number(Double((line ?? id) + index)), "column": 1],
      ]
      let chunkSpans = index < spans.count ? spans[index] : []
      if !chunkSpans.isEmpty {
        chunk["spans"] = .array(
          chunkSpans.map {
            ["start": .number(Double($0.0)), "end": .number(Double($0.1)), "kind": .string($0.2)]
          })
      }
      content.append(.object(chunk))
    }
    var object: [String: JSONValue] = [
      "id": .number(Double(id)),
      "instruction": registeredBy.map {
        ["keyword": .string(instruction), "registered-by": .number(Double($0))]
      }
        ?? .string(instruction),
      "content": .array(content),
    ]
    if displays[0].hasPrefix("RUN --detach") { object["detached"] = true }
    if let bodies {
      object["bodies"] = .array(
        bodies.map { $0.map { .array($0.map { .number(Double($0)) }) } ?? .null })
    }
    if let registers { object["registers"] = registers }
    statements.append(.object(object))
  }

  /// A run of a statement, in the block run `in`, with its values.
  mutating func run(
    _ id: Int, _ statement: Int, in parent: Int? = nil, round: Int? = nil, values: [JSONValue] = [],
    extra: [String: JSONValue] = [:]
  ) {
    var object: [String: JSONValue] = [
      "run": .number(Double(id)), "statement": .number(Double(statement)),
    ]
    if let parent { object["in"] = .number(Double(parent)) }
    if let round { object["round"] = .number(Double(round)) }
    if !values.isEmpty { object["values"] = .array(values) }
    runs.append(.object(object.merging(extra) { $1 }))
  }

  var plan: JSONValue {
    [
      "format": "wrappa-plan/2", "target": target.map { .string($0) } ?? .null,
      "statements": .array(statements), "run-order": .array(runs), "build-end": [],
      "warnings": .array(warnings), "signals": .array(signals), "files": [:],
    ]
  }

  /// An event, `seconds` after the last.
  mutating func event(
    _ kind: String, after seconds: Double = 1, _ fields: [String: JSONValue] = [:]
  ) {
    clock += seconds
    let time = Date(timeIntervalSince1970: 1_800_000_000 + clock)
    var object = fields
    object["kind"] = .string(kind)
    object["build"] = "b"
    object["time"] = .string(
      time.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    events.append(.object(object))
  }

  /// The time of the event `seconds` after the last.
  func time(after seconds: Double) -> Date {
    Date(timeIntervalSince1970: 1_800_000_000 + clock + seconds)
  }

  mutating func start(file: String = "app.wap") {
    event(
      "build-started", after: 0,
      [
        "format": "wrappa-events/1", "file": .string(file),
        "target": target.map { .string($0) } ?? .null,
        "inputs": .object(inputs), "out": "/Users/you/Games/Game.app",
      ])
    event("build-planned", after: 0, ["plan": plan])
  }

  mutating func reached(
    _ run: Int, ends: Bool = true, unchanged: Bool = false, after: Double = 0,
    reason: JSONValue? = nil
  ) {
    var fields: [String: JSONValue] = [
      "run": .number(Double(run)), "ends": .bool(ends), "unchanged": .bool(unchanged),
    ]
    if let reason { fields["cache-miss-reason"] = reason }
    event("statement-reached", after: after, fields)
  }

  mutating func ended(
    _ run: Int, _ outcome: String = "ran", duration: Double = 1, error: JSONValue? = nil
  ) {
    var fields: [String: JSONValue] = [
      "run": .number(Double(run)), "outcome": .string(outcome), "duration": .number(duration),
    ]
    if let error { fields["error"] = error }
    event("statement-ended", after: duration, fields)
  }

  /// A step reached and ended.
  mutating func step(
    _ run: Int, _ outcome: String = "ran", duration: Double = 1, unchanged: Bool = false
  ) {
    reached(run, unchanged: unchanged)
    ended(run, outcome, duration: duration)
  }

  mutating func output(_ run: Int, _ line: String, process: String? = nil) {
    var fields: [String: JSONValue] = [
      "run": .number(Double(run)), "stream": "stdout", "line": .string(line),
    ]
    if let process { fields["process"] = .string(process) }
    event("output", after: 0.1, fields)
  }

  mutating func trigger(
    _ run: Int?, _ signal: String, _ data: JSONValue = [:], replayed: Bool = false
  ) {
    event(
      "signal-triggered", after: 0.01,
      [
        "run": run.map { .number(Double($0)) } ?? .null, "signal": .string(signal), "data": data,
        "by": ["watcher": 1], "replayed": .bool(replayed),
      ])
  }

  mutating func finish(_ outcome: String = "succeeded", ran: Int = 0) {
    event(
      "build-finished", after: 0,
      [
        "outcome": .string(outcome), "duration": .number(clock),
        "steps": ["ran": .number(Double(ran)), "restored": 0, "failed": 0, "cancelled": 0],
      ])
  }

  /// The table drawn from the events so far, each row as written, in order.
  func drawn(
    _ reporter: BuildTable.Reporter = .plain, _ detail: BuildTable.Detail = .full,
    _ drawing: TableDrawing = TableDrawing(), sourceLocation: SourceLocation = #_sourceLocation
  ) -> [String] {
    var table = table(reporter, detail, sourceLocation: sourceLocation)
    return table.takeFinishedRows().map { $0.drawn(drawing) }
  }

  /// The table with every event applied. Once the build has finished, every failure the events
  /// carry is expected said at every reporter and detail level (`FailuresShownCheck`).
  func table(
    _ reporter: BuildTable.Reporter = .plain, _ detail: BuildTable.Detail = .full,
    sourceLocation: SourceLocation = #_sourceLocation
  ) -> BuildTable {
    FailuresShownCheck.expectSaid(events, sourceLocation: sourceLocation)
    var table = BuildTable(
      options: .init(
        reporter: reporter, detail: detail, home: "/Users/you", directory: "/Users/you/game"))
    for event in events { table.apply(event) }
    return table
  }

  /// A stage `game` (statement 100, run 1) with one step in it (statement 1, run 2).
  static func stage(_ display: String, spans: [(Int, Int, String)] = [], values: [JSONValue] = [])
    -> TableStream
  {
    var stream = TableStream()
    stream.statement(1, String(display.prefix { $0 != " " }), [display], spans: [spans])
    stream.statement(100, "STAGE", ["STAGE game", "END"], bodies: [[1], nil])
    stream.run(1, 100, extra: ["stage": "game", "from": .null])
    stream.run(2, 1, in: 1, values: values)
    return stream
  }

  /// A row's content, after its gutter.
  static func content(_ line: String) -> String {
    String(line.dropFirst(TableRow.gutter))
  }

  /// A row's status column.
  static func status(_ line: String) -> String {
    String(line.prefix(TableRow.statusWidth)).trimmingCharacters(in: .whitespaces)
  }

  /// Whether `lines` hold `run`, one after another.
  static func hasRun(_ lines: [String], _ run: [String]) -> Bool {
    guard lines.count >= run.count else { return false }
    return (0...(lines.count - run.count)).contains { Array(lines[$0..<($0 + run.count)]) == run }
  }
}
