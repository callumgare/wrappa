import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// Reading a node's words into its slots: one checker for the language's keywords, code
// instructions and the `.wap` file's own (docs/cli/lint.md § "What it checks" - every
// instruction given options and arguments it takes, each value of its kind).

extension Binder {
  /// A node's options and arguments, read into a form's slots; what doesn't fit is
  /// reported. A value with a `${…}` in it is left to planning, which works it out.
  mutating func bindSlots(_ node: Node, keyword: Keyword, form: KeywordForm)
    -> ([BoundOption], [BoundArgument])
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
    // docs/wrapp/syntax.md § "After `=`" - `=` needs a space on each side, which lint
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
        "unexpected-as",
        name == "MOUNT"
          ? "a MOUNT in a WITH is removed once its command ends, so there's nothing to name: "
            + "it takes no AS" : "\(name) makes nothing to name, so it takes no AS",
        at: asName.location)
    }
    if form.rest == .expression && node.expression == nil {
      report("wrong-argument-count", "\(name) needs an expression after it", at: node.location)
    }
    if (form.rest == .raw || form.bodyIsRaw) && node.raw == nil {
      report("wrong-argument-count", "\(name) needs a command", at: node.location)
    }
    return true
  }

  private mutating func bindOptions(_ node: Node, name: String, form: KeywordForm) -> [BoundOption]
  {
    var bound: [BoundOption] = []
    var given: Set<String> = []
    for case .option(let option) in node.items {
      guard
        let slot = form.slots.first(where: {
          $0.role == .option && $0.name == option.name && ($0.isWritten || bindsAnswer)
        })
      else {
        // docs/wrapp/instructions/mount.md § "MOUNT" - its type is its argument.
        if option.name == "type" && name.split(separator: " ").last == "MOUNT" {
          report(
            "unknown-option",
            "MOUNT has no option --type: its type is its argument, as in `MOUNT bind`",
            at: option.location)
        } else if let slot = form.slots.first(where: { $0.name == option.name && !$0.isWritten }) {
          report("unknown-option", Self.unwritten(slot, of: name), at: option.location)
        } else if !form.openOptions {
          report("unknown-option", "\(name) has no option --\(option.name)", at: option.location)
        } else if let reason = form.openOptionsUnchecked {
          unchecked.append(
            UncheckedUse(
              keyword: "\(name) --\(option.name)", reason: reason, location: option.location))
        }
        bound.append(
          BoundOption(
            name: option.name, value: unchecked(option.value), location: option.location,
            declared: false))
        continue
      }
      if given.contains(option.name) && !slot.repeats {
        report(
          "repeated-option", "--\(option.name) may be given once", at: option.location)
      }
      given.insert(option.name)
      // docs/wrapp/instructions/run.md § "`RUN --detach`" - whether its line ends at its `AS`
      // is known before any value is.
      if name == "RUN", option.name == Run.detachOption, option.value != nil {
        report(
          "wrong-kind", "RUN --detach is written bare: it takes no value", at: option.location)
      }
      let schema = slot.repeats ? (slot.schema.items ?? .any) : slot.schema
      bound.append(
        BoundOption(
          name: option.name, value: read(option, as: schema), location: option.location,
          declared: true))
    }
    for slot in form.slots
    where slot.role == .option && slot.required && !given.contains(slot.name) {
      report("missing-option", "\(name) needs --\(slot.name)", at: node.location)
    }
    return bound
  }

  /// Why an option only a handler's answer gives isn't written.
  /// - docs/wrapp/instructions/run.md § "RUN" - a `RUN`'s mounts are its `WITH`'s.
  private static func unwritten(_ slot: SlotDeclaration, of name: String) -> String {
    "\(name) has no option --\(slot.name): what's mounted while a RUN's command runs is each a "
      + "MOUNT in the WITH after it"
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
  /// (docs/wrapp/types.md § "Booleans given bare").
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
  /// (docs/wrapp/types.md § "A value in a word").
  mutating func read(_ word: Word, as schema: Schema, slot: String) -> BoundValue {
    guard let text = word.literal else { return .word(word) }
    if let handle = schema.handleKind {
      if !Schema.isHandleName(text) {
        report(
          "wrong-kind",
          "\(slot) takes a \(handle.word), written by its name: `\(text)` isn't one",
          at: word.location)
      }
      return .literal(.string(text))
    }
    if !schema.takesText, JSONText.depth(of: text) > ExpressionParser.deepest {
      report(
        "too-deep",
        "\(slot): the value nests more than \(ExpressionParser.deepest) deep: wrappa reads no "
          + "deeper", at: word.location)
      return .literal(.string(text))
    }
    let value = Kinds.read(text, as: schema)
    if let large = value.firstTooLarge {
      report(
        "number-too-large",
        "\(slot): \(JSONValue.number(large)) is ±2^53 (9007199254740992) or beyond, so it can't "
          + "be kept exactly", at: word.location)
      return .literal(value)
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
      // docs/wrapp/instructions/stage.md § "STAGE" - `STAGE <name> [FROM <stage or path>]`.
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
      // docs/wrapp/instructions/on.md § "`ON BUILD END`" - BUILD END isn't a watcher.
      if upper.count >= 4 && upper[1] == "ON" && upper[2] == "BUILD" && upper[3] == "END" {
        report("wrong-context", "BUILD END isn't a watcher, so no signal's", at: words[2].location)
        return nil
      }
      // docs/wrapp/instructions/return.md § "RETURN" - `RETURN SIGNAL ON <watcher>`: a
      // returned signal's name is left out, as its form has no name to take.
      let named = form.slots.contains { $0.role == .argument && $0.name == "name" }
      let on = named ? 1 : 0
      if upper.count >= on + 2 && upper[on] == "ON" { return Array(words.prefix(on)) }
      report(
        "wrong-argument-count",
        named
          ? "SIGNAL takes a name, then ON and its watcher, or opens a block"
          : "RETURN SIGNAL takes ON and its watcher, its name left out, or opens a block",
        at: node.location)
      return nil
    case .use:
      guard upper.count >= 2 && upper.last == "DIRECTLY" else { return words }
      // docs/wrapp/instructions/use.md § "USE" - AS <name> or DIRECTLY, never both.
      if node.asName != nil {
        report(
          "wrong-argument-count", "USE takes AS <name> or DIRECTLY, not both", at: node.location)
        return nil
      }
      return Array(words.dropLast())
    }
  }

  /// Arguments, by position.
  private mutating func bindArguments(
    _ words: [Word], node: Node, name: String, form: KeywordForm
  ) -> [BoundArgument] {
    var bound: [BoundArgument] = []
    var index = 0
    for slot in form.slots where slot.role == .argument {
      if slot.variadic {
        let schema = slot.schema.items ?? .any
        bound += words.dropFirst(index).map {
          BoundArgument(
            value: read($0, as: schema, slot: slot.name), slot: slot, location: $0.location)
        }
        index = words.count
        continue
      }
      guard index < words.count else {
        if slot.required {
          report("wrong-argument-count", "\(name) needs its \(slot.name)", at: node.location)
        }
        continue
      }
      bound.append(
        BoundArgument(
          value: read(words[index], as: slot.schema, slot: slot.name), slot: slot,
          location: words[index].location))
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
