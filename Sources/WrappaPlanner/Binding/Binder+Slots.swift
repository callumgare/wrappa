import WrappaExtensionKit
import WrappaSyntax

// Reading a node's words into its slots: one checker for the language's keywords, code
// instructions and the Wrappfile's own (docs/cli.md § "What it checks" - every
// instruction given options and arguments it takes, each value of its kind).

extension Binder {
  /// A node's options and arguments, read into a form's slots; what doesn't fit is
  /// reported. A value with a `${…}` in it is left to planning, which works it out (M2b).
  mutating func bindSlots(_ node: Node, keyword: Keyword, form: KeywordForm)
    -> ([BoundOption], [BoundValue])
  {
    let name = node.keyword.uppercased()
    guard checkLine(node, name: name, form: form) else { return ([], []) }
    let options = bindOptions(node, name: name, form: form)
    var words: [Word] = node.items.compactMap { if case .word(let word) = $0 { word } else { nil } }
    guard let argumentWords = connectives(&words, node: node, name: name, form: form) else {
      return (options, [])
    }
    return (options, bindArguments(argumentWords, node: node, name: name, form: form))
  }

  /// `=`, `AS`, and the rest of a line that's a command or an expression.
  private mutating func checkLine(_ node: Node, name: String, form: KeywordForm) -> Bool {
    // docs/wrappfile/syntax.md § "After `=`" - `=` needs a space on each side, which lint
    // explains where a declaration's name has an `=` in it.
    if form.assignment != .never, node.assignment == nil,
      form.slots.first(where: { $0.role == .argument })?.name == "name",
      case .word(let first)? = node.items.first(where: {
        if case .word = $0 { true } else { false }
      }),
      first.text.contains("=")
    {
      report(
        "equals-without-spaces",
        "`\(first.text)` is one word: an `=` needs a space on each side to give "
          + "\(name) a value, as in `\(name) name = value`.", at: first.location)
      return false
    }
    if form.assignment == .never, let assignment = node.assignment {
      report("unexpected-assignment", "\(name) takes no ` = ` value", at: assignment.location)
    }
    if form.assignment == .required, node.assignment == nil {
      report(
        "missing-assignment", "\(name) needs a value: \(name) <name> = <value>", at: node.location)
    }
    if let asName = node.asName, !form.named {
      report(
        "unexpected-as", "\(name) makes nothing to name, so it takes no AS", at: asName.location)
    }
    if form.rest == .expression && node.expression == nil {
      report("wrong-argument-count", "\(name) needs an expression after it", at: node.location)
    }
    if form.rest == .raw && node.raw == nil {
      report("wrong-argument-count", "\(name) needs a command", at: node.location)
    }
    return true
  }

  private mutating func bindOptions(_ node: Node, name: String, form: KeywordForm) -> [BoundOption]
  {
    var bound: [BoundOption] = []
    var given: Set<String> = []
    for case .option(let option) in node.items {
      guard let slot = form.slots.first(where: { $0.role == .option && $0.name == option.name })
      else {
        if !form.openOptions {
          report("unknown-option", "\(name) has no option --\(option.name)", at: option.location)
        }
        bound.append(
          BoundOption(name: option.name, value: unchecked(option.value), location: option.location))
        continue
      }
      if given.contains(option.name) && !slot.repeats {
        report(
          "repeated-option", "--\(option.name) may be given once", at: option.location)
      }
      given.insert(option.name)
      let schema = slot.repeats ? (slot.schema.items ?? .any) : slot.schema
      bound.append(
        BoundOption(
          name: option.name, value: read(option, as: schema), location: option.location))
    }
    for slot in form.slots
    where slot.role == .option && slot.required && !given.contains(slot.name) {
      report("missing-option", "\(name) needs --\(slot.name)", at: node.location)
    }
    return bound
  }

  /// An option's value, unread.
  private func unchecked(_ value: OptionValue?) -> BoundValue? {
    switch value {
    case nil: nil
    case .word(let word)?: word.literal.map { .literal(.string($0)) } ?? .word(word)
    case .expression(let expression)?: .expression(expression)
    }
  }

  /// An option's value read by its slot: given bare, `true` for a `bool` (or `any`) slot
  /// (docs/wrappfile/types.md § "Booleans given bare").
  private mutating func read(_ option: OptionItem, as schema: Schema) -> BoundValue? {
    switch option.value {
    case nil:
      if schema.type == "boolean" || (schema.type == nil && schema.handleKind == nil) {
        return .literal(true)
      }
      report("wrong-kind", "--\(option.name) needs a value", at: option.location)
      return nil
    case .word(let word):
      return read(word, as: schema, slot: "--" + option.name)
    case .expression(let expression):
      return .expression(expression)
    }
  }

  /// A word read by its slot's kind, checked when it's written out
  /// (docs/wrappfile/types.md § "A value in a word").
  mutating func read(_ word: Word, as schema: Schema, slot: String) -> BoundValue {
    guard let text = word.literal else { return .word(word) }
    if let handle = schema.handleKind {
      if !Schema.isHandleName(text) {
        report(
          "wrong-kind",
          "\(slot) takes a \(handle.rawValue), written by its name: `\(text)` isn't one",
          at: word.location)
      }
      return .literal(.string(text))
    }
    let value: JSONValue
    if schema.takesText {
      value = .string(text)
    } else {
      value = (try? JSONValue(json: text)) ?? .string(text)
    }
    if let problem = schema.problem(with: value) {
      report("wrong-kind", "\(slot): \(problem)", at: word.location)
    }
    return .literal(value)
  }

  /// Takes out the words a form's line reads as connecting words (`FROM`, `IN`, `ON`,
  /// `DIRECTLY`), leaving its arguments; nil when they're not where they should be, or
  /// the words aren't checked yet.
  private mutating func connectives(
    _ words: inout [Word], node: Node, name: String, form: KeywordForm
  ) -> [Word]? {
    let upper = words.map { ($0.literal ?? $0.text).uppercased() }
    switch form.words {
    case .slots:
      return words
    case .unchecked:
      return nil
    case .stage:
      // docs/wrappfile/instructions.md § "STAGE" - `STAGE <name> [FROM <stage or path>]`.
      if upper.count == 1 || (upper.count == 3 && upper[1] == "FROM") {
        return words.enumerated().filter { $0.offset != 1 }.map(\.element)
      }
      report(
        "wrong-argument-count", "STAGE takes a name, then FROM and what it's built from",
        at: words.indices.contains(1) ? words[1].location : node.location)
      return nil
    case .forLoop:
      if upper.count == 2 && upper[1] == "IN" { return [words[0]] }
      report("wrong-argument-count", "FOR takes a name, then IN and a list", at: node.location)
      return nil
    case .signalLine:
      if upper.count >= 2 && upper[1] == "ON" { return [words[0]] }
      report(
        "wrong-argument-count", "SIGNAL takes a name, then ON and its watcher, or opens a block",
        at: node.location)
      return nil
    case .use:
      if upper.count >= 2 && upper.last == "DIRECTLY" { return Array(words.dropLast()) }
      return words
    }
  }

  /// Arguments, by position.
  private mutating func bindArguments(
    _ words: [Word], node: Node, name: String, form: KeywordForm
  ) -> [BoundValue] {
    var bound: [BoundValue] = []
    var index = 0
    for slot in form.slots where slot.role == .argument {
      if slot.variadic {
        let schema = slot.schema.items ?? .any
        bound += words.dropFirst(index).map { read($0, as: schema, slot: slot.name) }
        index = words.count
        continue
      }
      guard index < words.count else {
        if slot.required {
          report("wrong-argument-count", "\(name) needs its \(slot.name)", at: node.location)
        }
        continue
      }
      bound.append(read(words[index], as: slot.schema, slot: slot.name))
      index += 1
    }
    if index < words.count {
      report(
        "wrong-argument-count",
        "\(name) takes \(index) argument\(index == 1 ? "" : "s"), given \(words.count)",
        at: words[index].location)
    }
    return bound
  }
}
