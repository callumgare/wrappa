import Foundation
import WrappaExtensionKit
import WrappaSyntax

// `INPUT`, `CONST`, `STATE` and `SET` along the run order:
// - docs/wrappfile/instructions.md § "INPUT"
// - docs/wrappfile/instructions.md § "CONST"
// - docs/wrappfile/instructions.md § "STATE"
// - docs/wrappfile/instructions.md § "SET"
// - docs/wrappfile/types.md § "Kinds"
extension Planning {
  /// Plans a declaration, or a `SET`: nothing a step runs, but what the steps below read
  /// (docs/building/planning.md § "Its schema" - declarations aren't steps).
  mutating func planDeclaration(_ keyword: String, _ node: BoundNode) {
    guard let name = Self.name(of: node.syntax) else { return }
    let namespace = keyword == "SET" ? "state" : keyword.lowercased()
    if keyword != "SET", isDeclared(namespace, name) {
      // docs/wrappfile/blocks-and-scope.md § "Inherited scope" - never declared twice.
      problems.append(
        Problem(
          check: "declared-twice",
          message: "\(namespace).\(name) is declared already: a \(keyword) is declared once",
          location: node.syntax.location))
      return
    }
    if keyword != "SET", declaresInLoop(keyword, at: node.syntax.location) { return }
    let id = declID(node.syntax.location)
    switch keyword {
    case "INPUT":
      planInput(name, node.syntax, id: id)
    case "CONST":
      let value = node.syntax.assignment.map { evaluate($0) } ?? .unknown
      let schema = kind(of: node.syntax, keyword, value: value).schema
      scope.consts[id] = checked(value, schema, "CONST \(name)", at: node.syntax.location)
    case "STATE":
      // docs/wrappfile/states-and-signals.md § "Declaring a signal" - a signal and a state
      // are never named alike.
      if isDeclared("signal", name) {
        problems.append(
          Problem(
            check: "signal-and-state-share-name",
            message: "STATE \(name): a signal is named \(name) here already, and a signal and a "
              + "state are never named alike", location: node.syntax.location))
      }
      let value = node.syntax.assignment.map { evaluate($0) }
      let schema = kind(of: node.syntax, keyword, value: value).schema
      scope.states[id] = Scope.StateSlot(
        schema: schema,
        value: value.map { checked($0, schema, "STATE \(name)", at: node.syntax.location) })
    default:
      planSet(name, node.syntax)
      return
    }
    scope.names[NameKey.value([], namespace, name)] = NameEntry(id: id)
  }

  /// A declaration binding found wrong is still made, its value unknown, so what reads it
  /// isn't reported again.
  mutating func declareFailed(_ node: BoundNode) {
    guard let name = Self.name(of: node.syntax) else { return }
    let keyword = node.syntax.keyword.uppercased()
    let id = declID(node.syntax.location)
    switch keyword {
    case "INPUT", "CONST", "STATE":
      let key = NameKey.value([], keyword.lowercased(), name)
      guard scope.names[key] == nil else { return }
      scope.names[key] = NameEntry(id: id)
      switch keyword {
      case "INPUT": scope.inputs[id] = Scope.InputSlot(value: .unknown)
      case "CONST": scope.consts[id] = .unknown
      default: scope.states[id] = Scope.StateSlot(value: .unknown)
      }
    case "SET":
      if let state = scope.declaration([], "state", name) { scope.states[state]?.value = .unknown }
    case "REGISTER INSTRUCTION":
      // Its uses aren't reported again: it's registered, with no body to expand.
      let key = NameKey.instruction(name)
      if scope.names[key] == nil { scope.names[key] = NameEntry(id: id) }
    default: break
    }
  }

  /// The name a declaration's first word gives.
  static func name(of node: Node) -> String? {
    for case .word(let word) in node.items { return word.literal }
    return nil
  }

  func isDeclared(_ namespace: String, _ name: String) -> Bool {
    scope.declaration([], namespace, name) != nil
  }

  /// A value checked against its declaration's kind; one that isn't of it is reported,
  /// naming both (docs/wrappfile/types.md § "A state's or constant's kind"), and unknown.
  mutating func checked(
    _ value: Evaluated, _ schema: Schema?, _ declaration: String, at location: SourceLocation
  ) -> Evaluated {
    guard let schema, case .value(let known) = value else { return value }
    if let problem = schema.problem(with: known) {
      problems.append(
        Problem(check: "wrong-kind", message: "\(declaration): \(problem)", location: location))
      return .unknown
    }
    // docs/wrappfile/types.md § "Kinds" - a field left out is its default.
    return .value(schema.filled(known))
  }

  /// `SET <name> = <expression>`: the state's next value along the run order, of its kind
  /// (docs/wrappfile/instructions.md § "SET").
  mutating func planSet(_ name: String, _ node: Node) {
    let value = node.assignment.map { evaluate($0) } ?? .unknown
    guard let id = scope.declaration([], "state", name), let state = scope.states[id] else {
      let lookup = Lookup(modules: [], namespace: "state", name: name, path: [])
      problems.append(scope.undeclared(lookup, at: node.location))
      return
    }
    let old = state.value
    scope.states[id]?.value = checked(value, state.schema, "SET \(name)", at: node.location)
    stateSet(id, from: old)
  }

  /// `INPUT`: its kind and default, and its value, given or its default
  /// (docs/wrappfile/input.md § "Declaring one", § "Its value").
  mutating func planInput(_ name: String, _ node: Node, id: DeclID) {
    let (schema, defaultValue) = kind(of: node, "INPUT", value: nil)
    var slot = Scope.InputSlot(schema: schema)
    // docs/modules/overview.md § "Importing" - a module declares no INPUTs, which the scope
    // check reports: one is its default, never given.
    if let given = request.inputs[name], scope.file == 0 {
      slot.value =
        schema.map { readGiven(given, name: name, schema: $0, at: node.location) } ?? .unknown
    } else {
      slot.value = defaultValue
    }
    scope.inputs[id] = slot
  }
}

// Kinds: docs/wrappfile/types.md § "Kinds".
extension Planning {
  /// The options of a declaration's kind, as written.
  struct KindOptions {
    var options: [String: OptionItem] = [:]

    init(_ node: Node) {
      for case .option(let option) in node.items { options[option.name] = option }
    }

    subscript(name: String) -> OptionItem? { options[name] }
  }

  /// A declaration's kind, from `--kind` and the options beside it, or, for a `STATE` or
  /// `CONST` without one, from its value; with an `INPUT`'s default. Nil when it can't be
  /// told, which is reported unless its value is unknown.
  mutating func kind(of node: Node, _ keyword: String, value: Evaluated?) -> (
    schema: Schema?, defaultValue: Evaluated?
  ) {
    let options = KindOptions(node)
    guard let base = baseKind(node, keyword, options, value: value) else { return (nil, nil) }
    var schema = constrained(base, options, keyword)
    // docs/wrappfile/types.md § "A state's or constant's kind" - a declared kind admits
    // null only when the declaration's value or default is null.
    var defaultValue: Evaluated?
    if let option = options["default"] {
      defaultValue = optionEvaluated(option, schema)
    }
    if defaultValue == .value(.null) || (options["kind"] != nil && value == .value(.null)) {
      schema = schema.admittingNull()
    }
    if let option = options["default"], let given = defaultValue {
      defaultValue = checked(given, schema, "--default", at: option.location)
      if case .value(.string(let path)) = defaultValue, schema.meaning == .hostRelativePath,
        !path.contains("://")
      {
        // A default is the Wrappfile's, so a relative one is in its folder.
        defaultValue = .value(.string(HostPath.full(path, folder: folder)))
      }
    }
    return (schema, defaultValue)
  }

  /// A kind narrowed by `--of`, `--one-of`, `--pattern`, `--min` and `--max`.
  private mutating func constrained(
    _ base: Schema, _ options: KindOptions, _ keyword: String
  ) -> Schema {
    var schema = base
    if let of = options["of"], let item = kindName(of, keyword) {
      switch schema.type {
      case "array": schema = schema.with("items", item.json)
      case "object": schema = schema.with("additionalProperties", item.json)
      default: report(of, "--of is the kind of a list's items, or an object's values")
      }
    }
    if let oneOf = options["one-of"], let values = oneOfValues(oneOf, schema) {
      schema = schema.oneOf(values)
    }
    if let pattern = options["pattern"], case .string(let regex)? = optionValue(pattern, .text) {
      if !schema.takesText {
        report(pattern, "--pattern is for text")
      } else if (try? NSRegularExpression(pattern: regex)) == nil {
        // docs/wrappfile/types.md § "Kinds" - ICU's regular expressions.
        problems.append(
          Problem(
            check: "bad-pattern",
            message: "--pattern=\(regex) isn't a regular expression (ICU's, as "
              + "NSRegularExpression reads one)", location: pattern.location))
      } else {
        schema = schema.pattern(regex)
      }
    }
    for bound in ["min", "max"] {
      guard let option = options[bound], case .number(let number)? = optionValue(option, .number)
      else { continue }
      switch schema.type {
      case "array" where number.rounded() != number || number < 0:
        report(
          option,
          "--\(bound) bounds a list's length, a whole number, not \(JSONValue.number(number))")
      case "array": schema = schema.with(bound + "Items", .number(number))
      case "number", "integer": schema = schema.with(bound + "imum", .number(number))
      default: report(option, "--\(bound) bounds a number, or a list's length")
      }
    }
    return schema
  }

  /// The kind `--kind` names; text for an `INPUT` without one; a `STATE`'s or `CONST`'s
  /// value's otherwise.
  private mutating func baseKind(
    _ node: Node, _ keyword: String, _ options: KindOptions, value: Evaluated?
  ) -> Schema? {
    if let option = options["kind"] {
      guard let schema = kindName(option, keyword) else { return nil }
      return schema
    }
    if keyword == "INPUT" || keyword == "PARAM" || keyword == "FIELD" { return .text }
    guard let value else {
      problems.append(
        Problem(
          check: "kind-needed",
          message: "STATE \(Self.name(of: node) ?? "") needs a value or a --kind: there's "
            + "nothing to take its kind from", location: node.location))
      return nil
    }
    guard case .value(let known) = value else { return nil }
    guard let schema = Kinds.inferred(from: known) else {
      let what =
        switch known {
        case .null: "null has no kind of its own"
        case .array(let items) where items.isEmpty: "an empty list says nothing of its items' kind"
        case .array: "its items differ in kind, or one says nothing of its kind"
        default: "a field's value says nothing of its kind"
        }
      problems.append(
        Problem(
          check: "kind-needed",
          message: "\(keyword) \(Self.name(of: node) ?? "") needs --kind: \(what)",
          location: node.location))
      return nil
    }
    return schema
  }

  /// The kind an option (`--kind`, `--of`) names, of a value's: never a handle's.
  private mutating func kindName(_ option: OptionItem, _ keyword: String) -> Schema? {
    guard case .string(let name)? = optionValue(option, .text) else { return nil }
    switch Kinds.named(name) {
    case .schema(let schema):
      if let handle = schema.handleKind {
        report(option, "a \(handle.rawValue) is a handle, never a value, so not a \(keyword)'s")
        return nil
      }
      return schema
    case .module, .unknown:
      // docs/wrappfile/types.md § "REGISTER KIND" - a kind of the Wrappfile's own, by its
      // name, or a module's, through the module's name.
      if let declared = declaredKind(name) { return declared }
      if Self.throughUnread(name.components(separatedBy: "::").dropLast(), in: scope.names) {
        return nil
      }
      problems.append(
        Problem(
          check: "unknown-kind",
          message: "--\(option.name)=\(name) isn't a kind: one of "
            + Kinds.names.joined(separator: ", ")
            + ", or one a REGISTER KIND declares above it (a module's through its name)",
          location: option.location))
      return nil
    }
  }

  /// `--one-of`: a list, or a word with no `${…}` not starting with `[`, split at its
  /// commas, each part read by the slot's kind (docs/wrappfile/types.md § "Kinds").
  private mutating func oneOfValues(_ option: OptionItem, _ schema: Schema) -> [JSONValue]? {
    if case .word(let word)? = option.value, let text = word.literal {
      return text.split(separator: ",", omittingEmptySubsequences: false).map {
        Kinds.read(String($0), as: schema)
      }
    }
    guard let value = optionValue(option, .any) else { return nil }
    guard let items = value.arrayValue else {
      report(option, "--one-of takes a list, or values split at their commas")
      return nil
    }
    return items
  }

  /// An option's value read by a kind: a word written out read as a word is, one with
  /// `${…}` or an expression worked out. Nil when it's unknown or reported.
  mutating func optionValue(_ option: OptionItem, _ schema: Schema) -> JSONValue? {
    known(
      optionEvaluated(option, schema), schema: schema, slot: "--\(option.name)",
      at: option.location)
  }

  /// An option's value read by a kind, not checked against it.
  mutating func optionEvaluated(_ option: OptionItem, _ schema: Schema) -> Evaluated {
    switch option.value {
    case nil: .value(true)
    case .word(let word):
      word.literal.map { .value(Kinds.read($0, as: schema)) } ?? value(of: word)
    case .expression(let expression): evaluate(expression)
    }
  }

  private mutating func report(_ option: OptionItem, _ message: String) {
    problems.append(Problem(check: "wrong-kind", message: message, location: option.location))
  }
}

extension Schema {
  /// The schema with a keyword set; the `$defs` of a kind set in it move to its root
  /// (docs/wrappfile/types.md § "The JSON form").
  func with(_ keyword: String, _ value: JSONValue) -> Schema {
    var object = json.objectValue ?? [:]
    object[keyword] = value
    return Schema(json: .object(object)).hoistingDefs()
  }
}
