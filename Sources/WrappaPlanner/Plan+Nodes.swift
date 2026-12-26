import WrappaCoreInstructions
import WrappaExtensionKit

extension PlannedStatement {
  /// Its text as planned, as its layer key holds it: its keyword, options and arguments,
  /// every value worked out, but not where it was written; a download's mirrors left out,
  /// as its checksum is in the key (docs/building/what-builds-keep.md § "Layers",
  /// docs/formats/plan.md § "The plan as JSON").
  package var keyNode: JSONValue {
    // docs/extensions/executable-handlers.md § "When it's built" - an execute step's key
    // covers what it was planned with: its input, needs and calls.
    if let execute {
      return [
        "execute": execute.input, "needs": Self.keyNeeds(execute.needs),
        "calls": .array(execute.calls.map(\.keyNode)), "process": .bool(execute.process),
        "ready": .bool(execute.ready), "stop": execute.stop ?? .null,
        "handler": handler?.json ?? .null,
      ]
    }
    // A code instruction's use, a call's: its steps, each as its key holds it.
    if let codeSteps {
      return ["keyword": .string(keyword), "steps": .array(codeSteps.map(\.keyNode))]
    }
    // A module's mount type may have a setting of that name, which means what it likes.
    let hasMirrors = keyword != "MOUNT" || arguments.first == "fetch"
    let node: JSONValue = [
      "keyword": .string(keyword),
      "options": Self.optionsJSON(options.filter { !hasMirrors || $0.name != "mirror" }),
      "arguments": .array(arguments),
    ]
    // docs/building/what-builds-keep.md § "Layers" - its WITH's ONs that can end it, and
    // its mounts, among its options; never one that only reports.
    guard let keyed = with?.keyed, !keyed.isEmpty else { return node }
    return node.setting("with", .array(keyed))
  }

  /// `at`, with `via`, the custom instructions it was expanded from
  /// (docs/formats/plan.md § "A launch's nodes").
  var atJSON: JSONValue {
    var json = at.json.objectValue ?? [:]
    json["via"] = .array(via.map(JSONValue.string))
    return .object(json)
  }

  /// A node in the generic shape every line has; a block's nodes as `body`, or its
  /// `branches` in its place; a loop's `condition`, or `name` and `list`; what follows `=`
  /// as `value` (docs/formats/plan.md § "A launch's nodes").
  var json: JSONValue {
    if let execute { return executeJSON(execute) }
    var json: [String: JSONValue] = [
      "keyword": .string(keyword),
      "options": Self.optionsJSON(options),
      "arguments": .array(arguments),
      "as": asName.map(JSONValue.string) ?? .null,
      "at": atJSON,
    ]
    if let branches {
      json["branches"] = .array(
        branches.map { ["condition": $0.condition ?? .null, "body": .array($0.body.map(\.json))] })
    } else {
      json["body"] = body.map { .array($0.map(\.json)) } ?? .null
    }
    if let launchWith { json["with"] = .array(launchWith.map(\.json)) }
    if let condition { json["condition"] = condition }
    if let loopName { json["name"] = .string(loopName) }
    if let list { json["list"] = list }
    if let value { json["value"] = value }
    if let unpacker { json["unpacker"] = .string(unpacker) }
    if let candidates {
      json["unpacker"] = .null
      json["candidates"] = .array(candidates.map { .string($0.by) })
    }
    if !handledBy.isEmpty { json["handled-by"] = .array(handledBy.map(\.json)) }
    if !rewrittenBy.isEmpty { json["rewritten-by"] = .array(rewrittenBy.map(JSONValue.string)) }
    if let handler { json["handler"] = handler.json }
    if let codeSteps { json["statements"] = .array(codeSteps.map(\.json)) }
    if let written { json["written"] = .string(written) }
    // docs/formats/plan.md § "A launch's nodes" - result is on a node in a build that
    // was given a value: a command runner's PARAM in a step's handled-by.
    if when == .planned, keyword == "PARAM" { json["result"] = result ?? .null }
    if keyed {
      json["key"] = key.map(JSONValue.string) ?? .null
    } else if keyWorkedOutWhenBuilt {
      json["key"] = .null
    }
    if let programs { json["programs"] = .array(programs.map(\.json)) }
    if let launchPrograms { json["programs"] = .array(launchPrograms) }
    if let schema { json["schema"] = schema }
    for (field, value) in launchFields { json[field] = value }
    if let searchPath { json["search-path"] = .array(searchPath.map(JSONValue.string)) }
    return .object(json)
  }

  /// An execute step's JSON (docs/formats/plan.md § "A launch's nodes"): its input, label,
  /// needs, calls, whether it's the process, `ready`, `stop`, its unknowns, its key (null
  /// when it's worked out when built, and always in a launch) and where it is.
  private func executeJSON(_ execute: PlannedExecute) -> JSONValue {
    var json: JSONValue = [
      "execute": execute.input, "label": execute.label.map(JSONValue.string) ?? .null,
      "needs": execute.needs, "calls": .array(execute.calls.map(\.json)),
      "process": .bool(execute.process), "ready": .bool(execute.ready),
      "stop": execute.stop ?? .null, "unknowns": .array(execute.unknowns),
      "name": .string(execute.name), "declared": .array(execute.declared.map(\.json)),
      "signals": .object(execute.signals.mapValues(\.json)),
      "key": key.map(JSONValue.string) ?? .null, "at": atJSON,
    ]
    if !handledBy.isEmpty {
      json = json.setting("handled-by", .array(handledBy.map(\.json)))
    }
    // docs/wrapp/states-and-signals.md § "Arming a signal" - a launch's code
    // instruction run as a process keeps the signals its --monitor-process names.
    if !options.isEmpty { json = json.setting("options", Self.optionsJSON(options)) }
    return json
  }

  /// Options as the plan's JSON gives them: each `{"name", "value"}`, a flag's without.
  static func optionsJSON(_ options: [Option]) -> JSONValue {
    .array(
      options.map { option in
        var json: [String: JSONValue] = ["name": .string(option.name)]
        if let value = option.value { json["value"] = value }
        return .object(json)
      })
  }

  /// Which handlers handle the node, or the candidates when that's decided when built.
  /// - docs/extensions/extension-points.md § "Which one is used"
  /// - docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER" - a command a runner
  ///   rewrote or runs shows which.
  func handlingLines(indent inner: String) -> [String] {
    var lines = rewrittenBy.map { inner + "# rewritten by \($0)" }
    for handling in handledBy {
      let what =
        switch handling.point {
        case .unpacker: "unpacked"
        case .pathScheme: "downloaded"
        case .commandRunner: "run"
        case .editor: "edited"
        case .mountType: "mounted"
        case .watchable: "watched"
        }
      lines.append(inner + "# \(what) by \(handling.by)")
      if [.commandRunner, .editor, .mountType].contains(handling.point) {
        for step in handling.allSteps {
          // A runner's PARAM as written, with what the RUN gave it under it, as an INPUT's
          // value is (docs/cli/plan.md § "wrappa plan").
          if step.when == .planned, step.keyword == "PARAM" {
            lines.append(inner + "  › " + (step.written ?? step.keyword))
            lines.append(inner + "    # is " + (step.result ?? .null).jsonText)
            continue
          }
          lines += step.lines(indent: inner + "  ").map { Self.marked($0, indent: inner + "  ") }
        }
      }
    }
    if let candidates {
      lines.append(
        inner + "# unpacked by: decided when built, of "
          + candidates.map(\.by).joined(separator: ", "))
    }
    return lines
  }

  /// The node as lines of text, a block's indented under it, each with where it was
  /// written.
  func lines(indent: String) -> [String] {
    if execute != nil || codeSteps != nil { return codeLines(indent: indent) }
    let place = "    # \(at.file):\(at.line)"
    if let block = blockLines(indent: indent) {
      let uses = (programs ?? []).map { indent + "  # uses " + Self.programText($0) }
      return [indent + block.head + place] + handlingLines(indent: indent + "  ") + uses
        + block.rest
    }
    var head = headText
    if let loopName, let list { head += " \(loopName) IN \(Self.conditionText(list))" }
    if keyword == "WHILE", let condition { head += " \(Self.conditionText(condition))" }
    if let value { head += " = \(Self.conditionText(value))" }
    var lines = [indent + head + place]
    let inner = indent + "  "
    lines += handlingLines(indent: inner)
    for program in programs ?? [] { lines.append(inner + "# uses " + Self.programText(program)) }
    if let branches {
      for (index, branch) in branches.enumerated() {
        if index > 0 {
          let condition = branch.condition.map { " IF " + Self.conditionText($0) } ?? ""
          lines.append(indent + "ELSE" + (keyword == "IF" ? condition : ""))
        } else if let condition = branch.condition {
          lines[0] = indent + head + " " + Self.conditionText(condition) + place
        }
        for node in branch.body { lines += node.lines(indent: inner) }
      }
    }
    for node in body ?? [] { lines += node.lines(indent: inner) }
    if body != nil || branches != nil {
      lines.append(
        indent
          + (keyword == "REPEAT" ? "UNTIL " + (condition.map(Self.conditionText) ?? "") : "END"))
    }
    return lines
  }

  /// A code instruction's use, its steps under it each after `› `, and an execute step's
  /// calls under it (docs/extensions/executable-handlers.md § "When the build is planned").
  private func codeLines(indent: String) -> [String] {
    guard let execute else {
      var lines = [indent + text + "    # \(at.file):\(at.line)"]
      for step in codeSteps ?? [] {
        lines += step.lines(indent: indent + "  ").map { line in
          step.execute != nil ? line : Self.marked(line, indent: indent + "  ")
        }
      }
      return lines
    }
    var head = indent + "› " + (via.last?.lowercased() ?? keyword.lowercased())
    if let label = execute.label { head += ": " + label }
    var lines = [head]
    for call in execute.calls {
      lines += call.lines(indent: indent + "  ").map { Self.marked($0, indent: indent + "  ") }
    }
    return lines
  }

  /// A step's line marked `› ` after its indent, its place left off.
  static func marked(_ line: String, indent: String) -> String {
    guard line.hasPrefix(indent) else { return line }
    var rest = String(line.dropFirst(indent.count))
    if let place = rest.range(of: "    # ", options: .backwards) {
      rest = String(rest[..<place.lowerBound])
    }
    return indent + "› " + rest
  }

  /// A program a step uses, as `wrappa plan` shows it under the step
  /// (docs/isolation.md § "How one is resolved"): `node /opt/…/bin/node` (its path alone,
  /// when it's written as one), then its
  /// installation and its interpreter, where it has them.
  static func programText(_ program: ResolvedProgram) -> String {
    programText(program.json)
  }

  /// A program as its JSON in a plan gives it (docs/formats/plan.md § "A step's run" -
  /// programs), as `wrappa plan` shows it.
  static func programText(_ program: JSONValue) -> String {
    let name = program["name"]?.stringValue ?? ""
    let path = program["path"]?.stringValue ?? ""
    var text = name == path ? path : "\(name) \(path)"
    if let installation = program["installation"]?.stringValue {
      text += ", installation \(installation)"
    }
    switch program["interpreter"] {
    case .string(let decided)?: text += ", interpreter \(decided)"
    case .object(let interpreter)?:
      text += ", interpreter (" + programText(.object(interpreter)) + ")"
    default: break
    }
    return text
  }

  /// The step as a line of text.
  public var text: String {
    var words = [keyword]
    for option in options {
      words.append("--\(option.name)" + (option.value.map { "=" + Self.wordText($0) } ?? ""))
    }
    for argument in arguments {
      if let command = WrappaExtensionKit.RawCommand(json: argument) {
        words.append(
          Self.launchCommandText(command) ?? (try? command.shellText()) ?? argument.jsonText)
      } else {
        words.append(Self.wordText(argument))
      }
    }
    return words.joined(separator: " ")
  }

  /// A value written as a word: text as it is, quoted if it has a space; anything else
  /// as JSON.
  static func wordText(_ value: JSONValue) -> String {
    // A launch's values are tagged.
    if let fields = value.objectValue, fields.count == 1,
      fields["value"] != nil || fields["expression"] != nil
    {
      return taggedText(value)
    }
    guard let text = value.stringValue else { return value.jsonText }
    if text.isEmpty || text.contains(where: { $0 == " " || $0 == "\t" || $0 == "\"" }) {
      return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    return text
  }

  /// A launch's tagged value as text: a value known when planned as a word, one known
  /// when reached as its expression, in `${…}`.
  static func taggedText(_ tagged: JSONValue) -> String {
    tagged["value"].map(wordText) ?? "${" + expressionText(tagged["expression"] ?? tagged) + "}"
  }

  /// A tagged value where an expression is written bare: a condition, a list, a value.
  static func conditionText(_ tagged: JSONValue) -> String {
    tagged["value"].map(\.jsonText) ?? expressionText(tagged["expression"] ?? tagged)
  }

  /// An expression known when reached, as it would be written
  /// (docs/formats/plan.md § "A launch's nodes" - the expression table).
  static func expressionText(_ expression: JSONValue) -> String {
    if let name = expression["read"]?.stringValue { return name }
    if let value = expression["value"] { return value.jsonText }
    if let given = expression["given"] ?? expression["word"] { return expressionText(given) }
    if let name = expression["op"]?.stringValue, let args = expression["args"]?.arrayValue {
      let operands = args.map(expressionText)
      return operands.count == 1
        ? "\(name) \(operands[0])" : "(" + operands.joined(separator: " \(name) ") + ")"
    }
    if let parts = expression["text"]?.arrayValue {
      return "\"" + parts.map { $0.stringValue ?? "${" + expressionText($0) + "}" }.joined() + "\""
    }
    if let base = expression["index"], let key = expression["key"] {
      return expressionText(base) + "[" + expressionText(key) + "]"
    }
    if let items = expression["list"]?.arrayValue {
      return "[" + items.map(expressionText).joined(separator: ", ") + "]"
    }
    if let fields = expression["object"]?.objectValue {
      return "{"
        + fields.sorted { $0.key < $1.key }.map { "\($0.key): \(expressionText($0.value))" }
        .joined(separator: ", ") + "}"
    }
    return expression.jsonText
  }

  /// A launch's command as text: each read as `${…}`, or its value's text.
  static func launchCommandText(_ command: WrappaExtensionKit.RawCommand) -> String? {
    var text = ""
    for part in command.parts {
      switch part {
      case .text(let piece): text += piece
      case .value(let read, _):
        guard read["value"] != nil || read["expression"] != nil else { return nil }
        text += read["value"].map { $0.stringValue ?? $0.jsonText } ?? taggedText(read)
      }
    }
    return text
  }
}

extension PlannedLaunch {
  /// In a launch, every value is tagged: `{"value": …}` for one known when planned,
  /// `{"expression": …}` for one known when reached; a block's states as the build's end
  /// leaves them (docs/formats/plan.md § "Its schema").
  var json: JSONValue {
    switch form {
    case .program(let path, let arguments):
      return ["program": ["path": .string(path), "arguments": .array(arguments)]]
    case .steps(let steps, let states):
      return [
        "statements": .array(steps.map(\.json)), "states": .object(states),
        "signals": .array(signals.map(\.json)),
      ]
    }
  }
}

extension PlannedStatement {
  /// The stage an `ADD stage://<stage>/…` step adds from, by its name in the plan.
  public var stageAddedFrom: String? {
    guard keyword == "ADD", let source = arguments.first?.stringValue,
      source.hasPrefix("stage://")
    else { return nil }
    return String(source.dropFirst("stage://".count).prefix { $0 != "/" })
  }

  /// The stages a step needs built before it: the one an `ADD` adds from, and those its
  /// mounts clone from, by their names in the plan.
  public var stagesNeeded: [String] {
    var names = stageAddedFrom.map { [$0] } ?? []
    for source in stageSources.values.sorted() {
      if let (stage, _) = StagePath.split(source), !names.contains(stage) { names.append(stage) }
    }
    // An execute step's calls are part of it: the stages they read are built before it.
    // A use's, a call's, are its steps'; a handled RUN's, its runner's steps'.
    for call in parts {
      for stage in call.stagesNeeded where !names.contains(stage) { names.append(stage) }
    }
    return names
  }

  /// The steps that are part of it: an execute step's calls, a code instruction's use's
  /// steps, and what handles it: a command runner's steps, a scheme's calls.
  var parts: [PlannedStatement] {
    (execute?.calls ?? []) + (codeSteps ?? []) + handledBy.flatMap { $0.steps + $0.calls }
  }
}
