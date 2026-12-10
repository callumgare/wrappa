import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A code instruction's steps: an instruction step planned as if written at the use, an
// execute step's needs checked and its calls planned
// (docs/extensions/extension-protocol.md § "Steps", § "What it needs").
extension Planning {
  /// An instruction step, or a call, as a line written at the use: its words read as the
  /// Wrappfile's are, bound as a line of a `REGISTER INSTRUCTION` body is, and placed on
  /// the use's line and column, so it's planned, and checked, as if written there.
  /// A custom instruction of the handler's module is named through the module, as the
  /// use's file names it.
  mutating func codeStep(
    _ step: JSONValue, index: Int, of useName: String, definition: Definition, asName: String?
  ) -> BoundNode? {
    let at = expansion.uses.last ?? SourceLocation(file: fileName, line: 1, column: 1)
    guard var instruction = step["instruction"]?.stringValue?.uppercased(), !instruction.isEmpty
    else {
      refuse(useName, "its step \(index + 1) is neither an instruction nor an execute step", at: at)
      return nil
    }
    if let text = Self.firstUnknown(in: step) {
      problems.append(
        Problem(
          check: "known-when-reached",
          message: "\(useName)'s step \(instruction) holds \(text), which is known only when the "
            + "launch reaches it: a step or call is fixed when the app is built, and only an "
            + "execute step's input may hold it", location: at))
      return nil
    }
    if !codeStepInstructions.contains(instruction) {
      let parts = useName.components(separatedBy: "::").dropLast()
      let named =
        definition.file == scope.file ? instruction : parts.map { $0 + "::" }.joined() + instruction
      guard program.files[scope.file].instructions[named] != nil else {
        refuse(
          useName,
          "its step \(instruction) isn't an instruction it may use: a step is ADD, RUN, EDIT, "
            + "START, STOP, WAIT, MOUNT, UNMOUNT, TRIGGER, APP or a custom instruction in its scope",
          at: at)
        return nil
      }
      instruction = named
    }
    let line: String
    do {
      line = try Self.line(
        instruction, options: step["options"]?.arrayValue ?? [],
        arguments: step["arguments"]?.arrayValue ?? [], asName: asName)
    } catch {
      refuse(
        useName, "its step \(instruction) can't be written as a line: \(error.message)", at: at)
      return nil
    }
    let text =
      String(repeating: "\n", count: max(at.line - 1, 0))
      + String(repeating: " ", count: max(at.column - 1, 0)) + line
    let tree = Parser.parse(text, file: at.file, signatures: Signatures())
    guard tree.problems.isEmpty, tree.nodes.count == 1 else {
      let why = tree.problems.first?.message ?? "it isn't one line"
      refuse(useName, "its step \(line) can't be read: \(why)", at: at)
      return nil
    }
    let (bound, found) = Binder.bindStep(
      tree.nodes[0], instructions: program.files[scope.file].instructions)
    problems += found
    return found.isEmpty ? bound : nil
  }

  /// The first `{"unknown": …}` a value holds, at any depth.
  static func firstUnknown(in value: JSONValue) -> String? {
    switch value {
    case .object(let fields):
      if fields.count == 1, case .string(let text)? = fields["unknown"] { return text }
      for key in fields.keys.sorted() {
        if let found = firstUnknown(in: fields[key]!) { return found }
      }
      return nil
    case .array(let items):
      for item in items {
        if let found = firstUnknown(in: item) { return found }
      }
      return nil
    default:
      return nil
    }
  }

  /// Every `{"unknown": …}` a value holds, in order.
  static func unknowns(in value: JSONValue) -> [String] {
    switch value {
    case .object(let fields):
      if fields.count == 1, case .string(let text)? = fields["unknown"] { return [text] }
      return fields.keys.sorted().flatMap { unknowns(in: fields[$0]!) }
    case .array(let items): return items.flatMap(unknowns(in:))
    default: return []
    }
  }

  /// Why a step can't be written as a line.
  struct LineUnwritable: Error {
    var message: String
  }

  /// A step as a Wrappfile line: its keyword, each option `--name` or `--name=<value>`,
  /// then its arguments, a `RUN`'s or `START`'s command as it is, and `AS <name>`. A `$`
  /// is written `$$`, so nothing in it is read as `${…}`.
  static func line(
    _ instruction: String, options: [JSONValue], arguments: [JSONValue], asName: String?
  ) throws(LineUnwritable) -> String {
    var words = [instruction]
    for option in options {
      guard let name = option["name"]?.stringValue, !name.isEmpty,
        name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
      else { throw LineUnwritable(message: "an option has no name it can be written with") }
      guard let value = option["value"] else {
        words.append("--" + name)
        continue
      }
      words.append("--\(name)=" + (try word(value)))
    }
    if ["RUN", "START"].contains(instruction) {
      guard arguments.count == 1, let command = arguments[0].stringValue else {
        throw LineUnwritable(message: "\(instruction) takes one argument, its command, as text")
      }
      guard !command.contains("\n"), !command.trimmingCharacters(in: .whitespaces).isEmpty else {
        throw LineUnwritable(message: "its command is one line, not empty")
      }
      words.append(command.replacingOccurrences(of: "$", with: "$$"))
    } else {
      for argument in arguments { words.append(try word(argument)) }
    }
    if let asName { words += ["AS", asName] }
    return words.joined(separator: " ")
  }

  /// A value as one word: text bare where it can be, quoted otherwise; anything else as
  /// its JSON, quoted.
  static func word(_ value: JSONValue) throws(LineUnwritable) -> String {
    let text: String
    switch value {
    case .string(let string):
      if string.contains("\n") { throw LineUnwritable(message: "a value is one line") }
      let plain =
        !string.isEmpty && !string.hasPrefix("--") && !string.hasPrefix("#")
        && !["[", "{"].contains(string.first) && string.uppercased() != "AS"
        && !string.contains(where: { " \t\"$\\".contains($0) })
      if plain { return string }
      text = string
    case .number, .bool, .null:
      return value.jsonText
    case .array, .object:
      text = value.jsonText
    }
    return "\""
      + text.replacingOccurrences(of: "\"", with: "\"\"")
      .replacingOccurrences(of: "$", with: "$$") + "\""
  }

  // MARK: Execute steps

  /// An execute step: its needs checked, its calls planned in order as if written at the
  /// use, the unknowns its input holds paired with their expressions
  /// (docs/extensions/extension-protocol.md § "Steps", § "At launch").
  mutating func executeStep(
    _ step: JSONValue, useName: String, handler: PlannedHandler, values: inout CodeUseValues,
    definition: Definition
  ) async -> PlannedStep? {
    let at = expansion.uses.last!
    let needs = step["needs"] ?? [:]
    guard needs.objectValue != nil else {
      refuse(useName, "an execute step's needs are an object", at: at)
      return nil
    }
    for (name, value) in [("needs", needs), ("stop", step["stop"] ?? .null)] {
      if let text = Self.firstUnknown(in: value) {
        problems.append(
          Problem(
            check: "known-when-reached",
            message: "\(useName)'s execute step's \(name) holds \(text), which is known only when "
              + "the launch reaches it: only its input may hold it", location: at))
        return nil
      }
    }
    guard let checkedNeeds = checkedNeeds(needs, useName: useName, at: at) else { return nil }
    var calls: [PlannedStep] = []
    for (index, call) in (step["calls"]?.arrayValue ?? []).enumerated() {
      guard
        let made = await plannedCall(call, index: index, useName: useName, definition: definition)
      else { return nil }
      calls += made
    }
    let input = step["execute"] ?? .null
    var recorded: [JSONValue] = []
    for text in Self.unknowns(in: input)
    where !recorded.contains(where: { $0["unknown"] == .string(text) }) {
      guard let expression = values.unknowns[text] else {
        problems.append(
          Problem(
            check: "refused",
            message: "\(useName)'s execute step holds the unknown \(text), which it wasn't given",
            location: at))
        return nil
      }
      recorded.append(["unknown": .string(text), "expression": expression])
    }
    var planned = PlannedStep(
      keyword: useName, options: [], arguments: [], at: at, via: expansion.via)
    planned.handler = handler
    planned.execute = PlannedExecute(
      input: input, label: step["label"]?.stringValue, needs: checkedNeeds, calls: calls,
      process: step["process"]?.boolValue ?? false, ready: step["ready"]?.boolValue ?? false,
      stop: step["stop"].flatMap { $0 == .null ? nil : $0 }, unknowns: recorded)
    return planned
  }

  /// A call, planned as if written at the use but not a step: its nodes, kept apart from
  /// the stage's, and nothing it does to what's alive or the run order kept.
  private mutating func plannedCall(
    _ call: JSONValue, index: Int, useName: String, definition: Definition
  ) async -> [PlannedStep]? {
    let problemsBefore = problems.count
    guard let bound = codeStep(call, index: index, of: useName, definition: definition, asName: nil)
    else { return nil }
    if flow.inLaunch {
      let made = await launchNode(bound)
      return problems.count == problemsBefore ? made : nil
    }
    let saved = (steps, signals, processes)
    steps = []
    await planNode(bound)
    let made = steps
    (steps, signals, processes) = saved
    return problems.count == problemsBefore ? made : nil
  }

  /// One file or program an execute step's work needs, its path written in full; nil
  /// when it isn't allowed, which is reported.
  private mutating func neededItem(
    _ item: JSONValue, kind: String, useName: String, at location: SourceLocation
  ) -> JSONValue? {
    var item = item
    var failed = false
    if let program = item["program"]?.stringValue, kind == "fs-access" {
      do {
        _ = try ProgramResolver(searchPath: request.searchPath, access: access).resolve(
          program)
      } catch {
        problems.append(
          Problem(
            check: error.check, message: "\(useName)'s work needs \(error.message)",
            location: location))
        failed = true
      }
    } else if let path = item["path"]?.stringValue {
      let pinned = item["checksum"]?.stringValue != nil
      if path.contains("://") {
        if !pinned && !access.allowsRequest(path) {
          problems.append(requestNotAllowed(path, useName: useName, at: location))
          failed = true
        }
      } else {
        let full = HostPath.full(path, folder: folder)
        item = item.setting("path", .string(full))
        if !pinned && !access.allows(URL(fileURLWithPath: full)) {
          problems.append(
            Problem(
              check: "path-not-allowed",
              message: "\(useName)'s work needs to read \(full), which is outside the app, "
                + "and nothing allows reading it: allow its folder (--allow-path), or pin "
                + "it with its checksum", location: location))
          failed = true
        }
      }
    }
    return failed ? nil : item
  }

  /// An execute step's needs, each allowed as the build's rules allow it, a relative path
  /// of the Mac's written in full from the use's folder
  /// (docs/extensions/extension-protocol.md § "What it needs").
  private mutating func checkedNeeds(
    _ needs: JSONValue, useName: String, at location: SourceLocation
  )
    -> JSONValue?
  {
    var checked = needs.objectValue ?? [:]
    var failed = false
    for (kind, value) in (needs.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
      switch kind {
      case "fs-access", "downloads":
        var items: [JSONValue] = []
        for item in value.arrayValue ?? [] {
          guard let made = neededItem(item, kind: kind, useName: useName, at: location) else {
            failed = true
            items.append(item)
            continue
          }
          items.append(made)
        }
        checked[kind] = .array(items)
      case "network-access":
        for item in value.arrayValue ?? [] {
          guard let url = item["url"]?.stringValue else { continue }
          if item["checksum"]?.stringValue == nil && !access.allowsRequest(url) {
            problems.append(requestNotAllowed(url, useName: useName, at: location))
            failed = true
          }
        }
      case "unlisted-downloads":
        // docs/extensions/extension-protocol.md § "What it needs" - a build only.
        if flow.inLaunch && value != false {
          problems.append(
            Problem(
              check: "unlisted-downloads-at-launch",
              message: "\(useName)'s work needs unlisted-downloads, which only a build has: a "
                + "launch has no layer cache to keep what it fetched, and may be offline; list "
                + "each download", location: location))
          failed = true
        }
      case "mounts", "stores":
        continue
      default:
        refuse(
          useName, "its execute step needs \(kind), which isn't a need wrappa knows", at: location)
        failed = true
      }
    }
    return failed ? nil : .object(checked)
  }

  private func requestNotAllowed(_ url: String, useName: String, at location: SourceLocation)
    -> Problem
  {
    Problem(
      check: "request-not-allowed",
      message: "\(useName)'s work needs to reach \(url), which nothing allows: allow it "
        + "(--allow-net-req), or pin it with its checksum", location: location)
  }
}

extension JSONValue {
  /// An object with one field set.
  func setting(_ key: String, _ value: JSONValue) -> JSONValue {
    var fields = objectValue ?? [:]
    fields[key] = value
    return .object(fields)
  }
}

extension Binder {
  /// One line a code instruction's answer gives, bound as a line of a `REGISTER
  /// INSTRUCTION` block's body is: what binding found wrong with it, and the node.
  static func bindStep(_ node: Node, instructions: [String: CustomInstruction]) -> (
    BoundNode, [Problem]
  ) {
    var binder = Binder(custom: instructions, usesModules: false)
    var frame = Frame(context: .handler)
    let bound = binder.bindNode(node, in: &frame, depth: 0)
    return (bound, binder.problems)
  }
}

extension Planning {
  /// docs/extensions/executable-handlers.md § "As a process" - one execute step marked as
  /// the process, or the plan fails.
  mutating func checkProcessStep(
    values: CodeUseValues, executes: [PlannedExecute], useName: String, at: SourceLocation
  ) {
    guard values.process && (executes.count != 1 || !executes[0].process) else { return }
    problems.append(
      Problem(
        check: "not-one-process-step",
        message: "\(useName) is run as a process (--monitor-process), so it answers with one "
          + "execute step marked as the process: it answered with \(executes.count) execute "
          + "step\(executes.count == 1 ? "" : "s"), \(executes.count { $0.process }) marked",
        location: at))
  }

  /// The hex of an implementation's SHA-256.
  static func hex(_ implementation: HandlerImplementation) -> String {
    (implementation.checksum ?? "").replacingOccurrences(of: "sha256:", with: "")
  }

  mutating func refuse(_ useName: String, _ message: String, at location: SourceLocation) {
    problems.append(
      Problem(check: "refused", message: "\(useName): \(message)", location: location))
  }
}
