import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaValues

/// A node of a `LAUNCH` block, as `launch.json` records it, in the generic shape every
/// line has: its `keyword`, `options`, `arguments`, `as`, `value`, a block's `body` or
/// `branches`, a loop's `condition`, or `name` and `list`, and `at`
/// (docs/formats/plan.md § "A launch's nodes"). The launcher reads no `.wap` file: this is
/// all it has of a step.
struct LaunchNode: Sendable {
  let json: JSONValue

  init(_ json: JSONValue) {
    self.json = json
  }

  var keyword: String { json["keyword"]?.stringValue ?? "" }

  /// Where it's written.
  var at: PlanLocation { PlanLocation(json: json["at"]) }

  /// `<keyword> at <file>:<line>`, as the log and the error window name a step.
  var named: String {
    "\(isDetachedRun ? "RUN --\(Run.detachOption)" : keyword) at \(at.step)"
  }

  var arguments: [JSONValue] { json["arguments"]?.arrayValue ?? [] }

  /// Each option written with this name's value, tagged, in order.
  func options(_ name: String) -> [JSONValue] {
    (json["options"]?.arrayValue ?? []).compactMap { option in
      option["name"]?.stringValue == name ? option["value"] : nil
    }
  }

  /// Whether an option is written with this name, with a value or without.
  func has(_ name: String) -> Bool {
    (json["options"]?.arrayValue ?? []).contains { $0["name"]?.stringValue == name }
  }

  /// Whether it's a `RUN --detach`: a process started, which the steps after it run beside.
  var isDetachedRun: Bool { keyword == "RUN" && has(Run.detachOption) }

  /// Its options in the order written, each name and value, tagged (nil for a flag).
  var allOptions: [(name: String, value: JSONValue?)] {
    (json["options"]?.arrayValue ?? []).compactMap { option in
      option["name"]?.stringValue.map { ($0, option["value"]) }
    }
  }

  /// The name after `AS`: a `RUN --detach`'s process's.
  var asName: String? { json["as"]?.stringValue }

  /// A block's nodes; none for a node without.
  var body: [LaunchNode] { (json["body"]?.arrayValue ?? []).map(LaunchNode.init) }

  /// An `IF`'s or `TRY`'s branches, each its condition (nil for an `ELSE`, and for both of
  /// a `TRY`'s) and its nodes.
  var branches: [(condition: JSONValue?, body: [LaunchNode])] {
    (json["branches"]?.arrayValue ?? []).map { branch in
      let condition = branch["condition"].flatMap { $0 == .null ? nil : $0 }
      return (condition, (branch["body"]?.arrayValue ?? []).map(LaunchNode.init))
    }
  }

  /// A statement's `WITH`'s nodes; none without one.
  var with: [LaunchNode] { (json["with"]?.arrayValue ?? []).map(LaunchNode.init) }

  /// Whether its `WITH` holds an `ON`, so its process, if it has one, is watched.
  var hearsItsProcess: Bool { with.contains { $0.keyword == "ON" } }

  /// Whether a `RUN --detach`'s `WITH` holds a `READY`, which it waits for.
  var waitsForItsReady: Bool {
    isDetachedRun && with.contains { $0.keyword == "ON" && $0.holdsReady }
  }

  private var holdsReady: Bool {
    (body + branches.flatMap(\.body)).contains { $0.keyword == "READY" || $0.holdsReady }
  }

  /// Whether it's a command an `ON` in a `WITH` gives its statement, or an `IF` of them.
  var isOwnCommand: Bool {
    switch keyword {
    case "STOP": arguments.isEmpty
    case "FAIL", "READY": true
    case "IF": branches.flatMap(\.body).allSatisfy(\.isOwnCommand)
    default: false
    }
  }

  /// A loop's condition (`WHILE`'s, `REPEAT`'s `UNTIL`), tagged.
  var condition: JSONValue? { json["condition"] }

  /// A `FOR`'s name, with the module names it's read through.
  var loopName: String? { json["name"]?.stringValue }

  /// A `FOR`'s list, tagged.
  var list: JSONValue? { json["list"] }

  /// What follows `=`, tagged: a `CONST`'s, `VAR`'s or `SET`'s.
  var value: JSONValue? { json["value"] }

  /// The name a `CONST`, `VAR` or `SET` declares or sets, with the module names it's read
  /// through (`mode`, `engine::mode`).
  var declaredName: String? { arguments.first?["value"]?.stringValue }

  /// The kind a value set when reached is checked against; nil for any value.
  var schema: Schema? {
    guard let json = json["schema"], json != .null else { return nil }
    return Schema(json: json)
  }

  /// A `RUN`'s programs as planned, each as written.
  var programs: [WrittenProgram] {
    (json["programs"]?.arrayValue ?? []).compactMap(WrittenProgram.init(json:))
  }

  /// A raw command's parts, each `${…}` tagged; nil for a node without one.
  var command: [JSONValue]? {
    arguments.lazy.compactMap { $0["command"]?.arrayValue }.first
  }

  /// `/bin/sh`'s arguments to run its command's text, a block's stopping at the first line
  /// that fails (docs/wrapp/syntax.md § "A command as a block").
  func shellArguments(_ text: String) -> [String] {
    let isBlock = arguments.contains { $0["command"] != nil && $0["block"] == true }
    return RawCommand(parts: [], isBlock: isBlock).shellArguments(text)
  }
}
