import WrappaExtensionKit
import WrappaSyntax

// A launch's steps and declarations, their values tagged: docs/building/planning.md
// § "Its schema", docs/wrappfile/instructions.md § "The block form".
extension Planning {
  /// A bound value, tagged.
  mutating func launchValue(_ value: BoundValue) -> JSONValue? {
    tagged(evaluated(value))
  }

  /// Its options, each value tagged; nil when one fails.
  mutating func launchOptions(_ node: BoundNode) -> [PlannedStep.Option]? {
    var options: [PlannedStep.Option] = []
    var failed = false
    for option in node.options {
      guard option.declared else {
        problems.append(
          Problem(
            check: "not-yet-supported",
            message: "\(node.syntax.keyword.uppercased()) --\(option.name): a command runner's "
              + "or editor's options are planned from M3", location: option.location))
        failed = true
        continue
      }
      guard let given = option.value else {
        options.append(.init(name: option.name, value: nil))
        continue
      }
      guard let value = launchValue(given) else {
        failed = true
        continue
      }
      options.append(.init(name: option.name, value: value))
    }
    return failed ? nil : options
  }

  /// A launch's `CONST`, `STATE` or `SET`: a node the app runs, with its `value`; what it
  /// declares is the launch's own, read below it in the launch, known when planned at the
  /// launch's top, read when reached in a block.
  mutating func launchDeclaration(_ node: BoundNode, _ keyword: String) -> PlannedStep? {
    let syntax = node.syntax
    guard let name = Self.name(of: syntax), let options = launchOptions(node) else { return nil }
    let value = syntax.assignment.map { evaluate($0) }
    if value == .unknown { return nil }
    let location = syntax.location
    if keyword == "SET" {
      guard let id = scope.declaration([], "state", name), let state = scope.states[id] else {
        let lookup = Lookup(modules: [], namespace: "state", name: name, path: [])
        problems.append(scope.undeclared(lookup, at: location))
        return nil
      }
      if let value, checked(value, state.schema, "SET \(name)", at: location) == .unknown {
        return nil
      }
    } else {
      if declaresInLoop(keyword, at: location) { return nil }
      let namespace = keyword.lowercased()
      guard !isDeclared(namespace, name) else {
        problems.append(
          Problem(
            check: "declared-twice",
            message: "\(namespace).\(name) is declared already: a launch starts from the "
              + "build's end, and nothing is declared twice", location: location))
        return nil
      }
      let schema = kind(of: syntax, keyword, value: value).schema
      if let value, checked(value, schema, "\(keyword) \(name)", at: location) == .unknown {
        return nil
      }
      let id = declID(location)
      scope.names[NameKey.value([], namespace, name)] = NameEntry(id: id)
      if keyword == "CONST" {
        let known = flow.launchBlocks == 0 && { if case .value? = value { true } else { false } }()
        scope.consts[id] =
          known ? value! : .reached(["read": .string(scope.readPrefix + "const.\(name)")])
      } else {
        scope.states[id] = Scope.StateSlot(schema: schema, value: .reached(["read": "launch"]))
      }
    }
    var planned = PlannedStep(
      keyword: keyword, options: options, arguments: [["value": .string(scope.readPrefix + name)]],
      at: location,
      via: expansion.via)
    planned.value = value.flatMap { tagged($0) }
    return planned
  }

  /// A step in a launch (`RUN`), its values tagged: a raw command's read parts too, the
  /// command itself staying `{"command": […]}`.
  mutating func launchStep(_ node: BoundNode, _ keyword: String) -> PlannedStep? {
    guard let options = launchOptions(node) else { return nil }
    var arguments: [JSONValue] = []
    for argument in node.arguments {
      guard let value = launchValue(argument.value) else { return nil }
      arguments.append(value)
    }
    if let raw = node.syntax.raw {
      guard let parts = launchRawParts(raw) else { return nil }
      arguments.append(WrappaExtensionKit.RawCommand(parts: parts).json)
    }
    return PlannedStep(
      keyword: keyword, options: options, arguments: arguments, at: node.syntax.location,
      via: expansion.via)
  }

  /// A raw command's parts in a launch: each `${…}` tagged, one known when planned checked
  /// as a build's is (docs/wrappfile/syntax.md § "A raw command").
  mutating func launchRawParts(_ raw: WrappaSyntax.RawCommand)
    -> [WrappaExtensionKit.RawCommand.Part]?
  {
    var parts: [WrappaExtensionKit.RawCommand.Part] = []
    var failed = false
    for (index, part) in raw.parts.enumerated() {
      switch part {
      case .text(let text): parts.append(.text(text))
      case .value(let expression, let quoting):
        let quoted = WrappaExtensionKit.RawCommand.Quoting(rawValue: quoting.rawValue) ?? .none
        let value = evaluate(expression)
        if case .value(let known) = value,
          let problem = Self.unquotable(known, quoted)
            ?? Self.listGlued(known, at: index, in: raw.parts)
        {
          problems.append(
            Problem(check: "value-not-quotable", message: problem, location: expression.location))
          failed = true
          continue
        }
        guard let tagged = tagged(value) else {
          failed = true
          continue
        }
        parts.append(.value(tagged, quoting: quoted))
      }
    }
    return failed ? nil : parts
  }
}
