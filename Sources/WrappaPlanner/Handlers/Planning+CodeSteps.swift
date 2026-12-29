import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A code instruction's steps: an instruction step planned as if written at the use, an
// execute step's needs checked and its calls planned
// (docs/extensions/protocol/actions.md § "Statements", docs/extensions/protocol/needs.md § "What it needs").
extension Planning {
  /// An instruction step, or a call, as a line written at the use: its words read as the
  /// `.wap` file's are, bound as a line of a `REGISTER INSTRUCTION` body is, and placed on
  /// the use's line and column, so it's planned, and checked, as if written there.
  /// A custom instruction of the handler's module is named through the module, as the
  /// use's file names it.
  mutating func codeStep(
    _ step: JSONValue, index: Int, of useName: String, definition: Definition, asName: String?
  ) -> BoundStatement? {
    let at = expansion.uses.last ?? SourceLocation(file: fileName, line: 1, column: 1)
    guard var instruction = step["instruction"]?.stringValue?.uppercased(), !instruction.isEmpty
    else {
      refuse(useName, "its step \(index + 1) is neither an instruction nor an execute step", at: at)
      return nil
    }
    // docs/extensions/protocol/messages.md § "At launch" - a step or call holding an
    // unknown fails the plan; only a launch's use is sent one.
    if flow.inLaunch, let text = Self.firstUnknown(in: step) {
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
    // docs/wrapp/blocks-and-scope.md § "Body contexts" - a custom instruction named like a
    // keyword is one line of words where the keyword isn't taken.
    let custom = Signatures.sharingKeywords(program.files[scope.file].instructions.keys)
    let tree = Parser.parse(text, file: at.file, signatures: Signatures(custom: custom))
    guard tree.problems.isEmpty, tree.nodes.count == 1 else {
      let why = tree.problems.first?.message ?? "it isn't one line"
      refuse(useName, "its step \(line) can't be read: \(why)", at: at)
      return nil
    }
    if ["RUN", "START"].contains(instruction),
      let why = Self.commandMisread(
        tree.nodes[0], command: step["arguments"]?.arrayValue?.first?.stringValue ?? "",
        options: step["options"]?.arrayValue?.count ?? 0, asName: asName)
    {
      refuse(useName, "its step \(instruction)'s command can't be written as it is: \(why)", at: at)
      return nil
    }
    var (bound, found) = Binder.bindStep(
      tree.nodes[0], instructions: program.files[scope.file].instructions)
    problems += found
    // docs/formats/events.md § "The builder's events" - written is the line
    // the handler gave.
    bound.written = line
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

  /// A step as a `.wap` file line: its keyword, each option `--name` or `--name=<value>`,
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
      guard !Self.breaksLine(command), !command.trimmingCharacters(in: .whitespaces).isEmpty
      else {
        throw LineUnwritable(message: "its command is one line, not empty")
      }
      words.append(command.replacingOccurrences(of: "$", with: "$$"))
    } else {
      for argument in arguments { words.append(try word(argument)) }
    }
    if let asName { words += ["AS", asName] }
    return words.joined(separator: " ")
  }

  /// Why a `RUN`'s or `START`'s command, written as a line, isn't read back as exactly
  /// the command the handler gave: a leading `--…` read as an option, a last `AS <name>`
  /// as a name, a last `\` as a continued line, or blanks at either end, which a raw
  /// command drops (docs/wrapp/syntax.md § "A raw command"). `nil` when it is.
  static func commandMisread(
    _ node: Node, command: String, options: Int, asName: String?
  ) -> String? {
    let blanks = CharacterSet(charactersIn: " \t")
    if command.trimmingCharacters(in: blanks) != command {
      return "it starts or ends with a blank, which a command's line drops"
    }
    if command.hasSuffix("\\") {
      return "it ends with a \\, which would continue its line"
    }
    let read = (node.raw?.parts ?? []).map { part -> String in
      if case .text(let text) = part { return text }
      return "\u{0}"
    }.joined()
    if node.items.count != options {
      return "it starts with what reads as an option, \(command.split(separator: " ")[0])"
    }
    if node.asName?.text != asName {
      return "it ends with what reads as a name, AS \(node.asName?.text ?? "")"
    }
    return read == command ? nil : "it's read back as \(read)"
  }

  /// Whether text holds a line break, `\r` or `\n`: a `\r\n` is one `Character`, so it's
  /// looked for among the scalars.
  static func breaksLine(_ text: String) -> Bool {
    text.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
  }

  /// A value as one word: text bare where it can be, quoted otherwise; anything else as
  /// an expression of its value, `${3}`, `${["a", 1]}`, which keeps its kind.
  ///
  /// Text that would read as JSON (`123`, `true`, `[1]`, `"a"`) is written as an
  /// expression, `${"123"}`, which keeps it text, and a number, list or object is never
  /// written bare or quoted, which a slot of text would read as text: a word that's
  /// exactly one `${…}` keeps its value's kind
  /// (docs/wrapp/types.md § "A value in a word").
  static func word(_ value: JSONValue) throws(LineUnwritable) -> String {
    guard case .string(let string) = value else { return "${" + (try expression(value)) + "}" }
    if breaksLine(string) { throw LineUnwritable(message: "a value is one line") }
    if (try? JSONValue(json: string)) != nil { return "${" + quoted(string) + "}" }
    // A `=` alone is what comes before an expression, and a word starting with one may
    // be read as one written without its space.
    let plain =
      !string.isEmpty && !string.hasPrefix("--") && !string.hasPrefix("#")
      && !string.hasPrefix("=") && !["[", "{"].contains(string.first)
      && string.uppercased() != "AS" && string != "WITH"
      && !string.contains(where: { " \t\"$\\".contains($0) })
    return plain ? string : quoted(string)
  }

  /// A value as an expression that's exactly it: text quoted, a list's items and an
  /// object's keys and values in turn (docs/wrapp/value-expressions.md § "Values").
  static func expression(_ value: JSONValue) throws(LineUnwritable) -> String {
    switch value {
    case .string(let string):
      if breaksLine(string) { throw LineUnwritable(message: "a value is one line") }
      return quoted(string)
    case .number, .bool, .null:
      return value.jsonText
    case .array(let items):
      var written: [String] = []
      for item in items { written.append(try expression(item)) }
      return "[" + written.joined(separator: ", ") + "]"
    case .object(let fields):
      var written: [String] = []
      for key in fields.keys.sorted() {
        if breaksLine(key) { throw LineUnwritable(message: "a key is one line") }
        written.append(quoted(key) + ": " + (try expression(fields[key]!)))
      }
      return "{" + written.joined(separator: ", ") + "}"
    }
  }

  /// Text quoted as a word or an expression quotes it: a `"` doubled, a `$` written `$$`.
  static func quoted(_ text: String) -> String {
    "\""
      + text.replacingOccurrences(of: "\"", with: "\"\"")
      .replacingOccurrences(of: "$", with: "$$") + "\""
  }

  // MARK: Execute steps

  /// An execute step: its needs checked, its calls planned in order as if written at the
  /// use, the unknowns its input holds paired with their expressions
  /// (docs/extensions/protocol/actions.md § "Statements", docs/extensions/protocol/messages.md § "At launch").
  mutating func executeStep(
    _ step: JSONValue, useName: String, handler: PlannedHandler, values: inout CodeUseValues,
    definition: Definition
  ) async -> PlannedStatement? {
    let at = expansion.uses.last!
    let needs = step["needs"] ?? [:]
    // docs/extensions/protocol/messages.md § "At launch" - only a launch's use is sent
    // unknowns, so only there is one in its needs or stop a value it can't have.
    if flow.inLaunch {
      for (name, value) in [("needs", needs), ("stop", step["stop"] ?? .null)] {
        if let text = Self.firstUnknown(in: value) {
          problems.append(
            Problem(
              check: "known-when-reached",
              message: "\(useName)'s execute step's \(name) holds \(text), which is known only "
                + "when the launch reaches it: only its input may hold it", location: at))
          return nil
        }
      }
    }
    // A module's handler names its module's stores by their short names, as it does its
    // variables, whatever the importer called the module and wherever it's used
    // (docs/extensions/executable-handlers.md § "When the build is planned" - it names
    // variables as they're named where it was registered).
    // A name the module doesn't have is found where the use is: a store an importer's
    // mount names in its settings (`source=store://saves`), which the type's steps reach.
    let namesBefore = scope.names
    if program.files.indices.contains(definition.file), program.files[definition.file].isModule,
      let instance = instances[definition.file]
    {
      scope.names = namesBefore.merging(instance.names) { _, module in module }
    }
    let checked = await checkedNeeds(needs, useName: useName, at: at)
    scope.names = namesBefore
    guard let checkedNeeds = checked else {
      return nil
    }
    guard
      let (calls, declared) = await plannedCalls(
        step["calls"]?.arrayValue ?? [], useName: useName, definition: definition)
    else { return nil }
    let input = step["execute"] ?? .null
    // docs/formats/plan.md § "A launch's nodes" - unknowns are a launch's: `[]` in a build,
    // where every value is known, and an object that looks like one is the handler's own.
    var recorded: [JSONValue] = []
    for text in flow.inLaunch ? Self.unknowns(in: input) : []
    where !recorded.contains(where: { $0["unknown"] == .string(text) }) {
      guard let expression = values.unknowns[text] else {
        problems.append(
          Problem(
            check: "refused",
            message: "\(useName)'s execute step holds the unknown \(text), which it wasn't given",
            location: at))
        return nil
      }
      var entry: JSONValue = ["unknown": .string(text), "expression": expression]
      // docs/wrapp/paths.md § "Where a path can have a scheme" - a path known only
      // when reached isn't resolved: the launcher fails the step if it has a scheme.
      if values.pathUnknowns.contains(text) { entry = entry.setting("path", true) }
      recorded.append(entry)
    }
    var planned = PlannedStatement(
      keyword: useName, options: [], arguments: [], at: at, via: expansion.via)
    planned.handler = handler
    planned.execute = PlannedExecute(
      input: input, label: step["label"]?.stringValue, needs: checkedNeeds.json,
      calls: calls, process: step["process"]?.boolValue ?? false,
      ready: step["ready"]?.boolValue ?? false,
      stop: step["stop"].flatMap { $0 == .null ? nil : $0 }, unknowns: recorded)
    planned.execute?.declared = declared
    planned.execute?.name = definition.name
    planned.stores = checkedNeeds.stores
    planned.stageSources = checkedNeeds.stageSources
    planned.handledBy = checkedNeeds.handlings
    // docs/building/what-builds-keep.md § "Layers" - the programs that resolved a path among
    // the use's values are in its execute steps' keys, as a step's source's are.
    planned.resolvedBy = values.resolvedBy
    // The use's folder, which a relative path of the Mac's its work asks to download is in.
    planned.folder = folder.path(percentEncoded: false)
    return planned
  }

  /// Declared calls, each planned in order, and as declared: nil when one can't be, which
  /// is reported.
  mutating func plannedCalls(_ given: [JSONValue], useName: String, definition: Definition)
    async -> (calls: [PlannedStatement], declared: [DeclaredCall])?
  {
    var calls: [PlannedStatement] = []
    var declared: [DeclaredCall] = []
    for (index, call) in given.enumerated() {
      guard
        let made = await plannedCall(call, index: index, useName: useName, definition: definition)
      else { return nil }
      calls += made
      // docs/extensions/protocol/needs.md § "`call`: running an instruction" - a call
      // is compared with the call as declared, not as planned.
      declared.append(
        DeclaredCall(
          call: [
            "instruction": call["instruction"] ?? .null, "options": call["options"] ?? [],
            "arguments": call["arguments"] ?? [],
          ], nodes: made.count))
    }
    return (calls, declared)
  }

  /// A call, planned as if written at the use but not a step: its nodes, kept apart from
  /// the stage's, and nothing it does to what's alive or the run order kept.
  mutating func plannedCall(
    _ call: JSONValue, index: Int, useName: String, definition: Definition
  ) async -> [PlannedStatement]? {
    let problemsBefore = problems.count
    guard let bound = codeStep(call, index: index, of: useName, definition: definition, asName: nil)
    else { return nil }
    if flow.inLaunch {
      let made = await launchNode(bound)
      return problems.count == problemsBefore ? made : nil
    }
    let saved = (steps, signals, processes)
    steps = []
    // A call an execute step declares is part of it, with no run of its own.
    recorder.suspended += 1
    await planNode(bound)
    recorder.suspended -= 1
    let made = steps
    (steps, signals, processes) = saved
    return problems.count == problemsBefore ? made : nil
  }
}

extension Binder {
  /// One line a code instruction's answer gives, bound as a line of a `REGISTER
  /// INSTRUCTION` block's body is: what binding found wrong with it, and the node.
  static func bindStep(_ node: Node, instructions: [String: CustomInstruction]) -> (
    BoundStatement, [Problem]
  ) {
    var binder = Binder(custom: instructions, usesModules: false)
    binder.bindsAnswer = true
    var frame = Frame(context: .handler)
    let bound = binder.bindNode(node, in: &frame, depth: 0)
    return (bound, binder.problems)
  }
}
