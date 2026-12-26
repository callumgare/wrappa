import Foundation
import WrappaExtensionKit
import WrappaSyntax

/// Binding: walks the syntax tree with the body context each node is in, checks each node is
/// one its context takes, and reads its words into its slots
/// (docs/architecture.md § "The parser and the planner").
package struct Binder {
  var problems: [Problem] = []
  var warnings: [Problem] = []
  var unchecked: [UncheckedUse] = []
  /// The instructions the `.wap` file registers, by name in upper case, and those of the
  /// modules it imports, by their names through their modules' (`TOOLS::INSTALL`).
  let custom: [String: CustomInstruction]
  /// Whether a module the `.wap` file imports wasn't read, so a name with `::` nothing
  /// else has may be one of its instructions, unchecked.
  let usesModules: Bool
  /// The handles the `REGISTER INSTRUCTION` body being bound declares, by name: a `RETURN`
  /// naming one returns it, rather than using an instruction of that name.
  var bodyHandles: [Set<String>] = []
  /// For each `REGISTER INSTRUCTION` body being bound, whether a line so far has made it a
  /// build's or a launch's, and which line.
  var bodyModes: [(mode: CustomInstruction.Mode, line: Int)?] = []
  /// The custom instructions in scope where the binder is, of those named like one of
  /// wrappa's own (`nameTaken`).
  var clashes: Set<String> = []
  /// Those in scope at the end of each stage bound so far, which a stage `FROM` it has.
  var stageClashes: [String: Set<String>] = [:]

  /// Binds a parsed `.wap` file, on a thread of its own with a stack deep enough for
  /// blocks nested as deep as `deepest`: a task's stack is too small for it.
  /// Its modules aren't read: an instruction named with `::` is left unchecked.
  package static func bind(_ tree: SyntaxTree) -> BoundTree {
    bind(
      tree, instructions: CustomInstruction.registered(in: tree.nodes),
      unresolvedModules: tree.nodes.anySatisfies { $0.keyword.uppercased() == "USE" })
  }

  /// Binds a parsed `.wap` file whose modules are read: the instructions it can use, its
  /// own and its modules', and whether a module couldn't be read.
  static func bind(
    _ tree: SyntaxTree, instructions: [String: CustomInstruction], unresolvedModules: Bool
  ) -> BoundTree {
    DeepStack.run {
      bindHere(tree, instructions: instructions, unresolvedModules: unresolvedModules)
    }
  }

  /// Binds a parsed `.wap` file on the current thread.
  static func bindHere(
    _ tree: SyntaxTree, instructions: [String: CustomInstruction], unresolvedModules: Bool
  ) -> BoundTree {
    var binder = Binder(custom: instructions, usesModules: unresolvedModules)
    var frame = Frame.file
    let nodes = binder.bindBody(tree.nodes, in: &frame)
    return BoundTree(
      nodes: nodes, problems: binder.problems, warnings: binder.warnings,
      unchecked: binder.unchecked)
  }

  mutating func report(_ check: String, _ message: String, at location: SourceLocation) {
    problems.append(Problem(check: check, message: message, location: location))
  }

  /// How deep blocks may nest: deeper, the file is refused rather than walked, so
  /// nothing recurses past it on a task's small stack.
  static let deepest = 64

  mutating func bindBody(_ nodes: [Node], in frame: inout Frame, depth: Int = 0) -> [BoundStatement]
  {
    nodes.map { bindNode($0, in: &frame, depth: depth) }
  }

  mutating func bindNode(_ node: Node, in frame: inout Frame, depth: Int) -> BoundStatement {
    let before = problems.count
    let words = node.keyword.split(separator: " ").map { $0.uppercased() }
    var bound = BoundStatement(
      syntax: node, meaning: .unknown, returned: nil, returnedUse: nil, context: frame.context,
      options: [],
      arguments: [], form: nil, body: nil, branches: [], isWellFormed: true)
    var bodyRule = BodyRule.none
    var point: String?
    if words.first == "RETURN" {
      bodyRule = bindReturn(node, words: words, frame: &frame, into: &bound)
    } else if let keyword = KeywordTable.keyword(startingWith: words),
      keyword.words.count == words.count, !usesCustom(keyword, in: frame)
    {
      bound.meaning = .keyword(keyword)
      checkName(of: node, keyword: keyword)
      checkNameTaken(by: keyword, at: node.location)
      if accept(keyword, node, in: &frame) {
        let form = Self.form(of: keyword, node, named: true)
        bound.form = form
        (bound.options, bound.arguments) = bindSlots(node, keyword: keyword, form: form)
      }
      bodyRule = keyword.body
      point = keyword.words.count == 2 && keyword.words[0] == "REGISTER" ? keyword.words[1] : nil
    } else {
      bound.meaning = bindUse(node, in: &frame, into: &bound, checkingContext: true)
    }
    let outside = enterClashes(of: node, bound.meaning)
    if let body = node.body {
      if point == "INSTRUCTION" {
        bodyHandles.append(Self.handleNames(in: body, depth: 0))
        bodyModes.append(nil)
      }
      bindBody(
        of: node, body, rule: bodyRule, point: point, frame: frame, depth: depth, into: &bound)
      if point == "INSTRUCTION" {
        bodyHandles.removeLast()
        bodyModes.removeLast()
      }
    }
    leaveClashes(of: node, bound.meaning, to: outside)
    if point == "INSTRUCTION", let body = bound.body { checkReturns(in: body) }
    bound.isWellFormed = problems.count == before
    return bound
  }

  /// A node's body and branches, in the frame its keyword opens.
  private mutating func bindBody(
    of node: Node, _ body: [Node], rule: BodyRule, point: String?, frame: Frame, depth: Int,
    into bound: inout BoundStatement
  ) {
    guard depth < Self.deepest else {
      report(
        "too-deep", "Blocks nest more than \(Self.deepest) deep here: wrappa reads no deeper.",
        at: node.location)
      bound.body = []
      return
    }
    let child = frame.child(rule, point: point)
    var first = child
    bound.body = bindBody(body, in: &first, depth: depth + 1)
    // docs/wrapp/instructions/signal.md § "SIGNAL" - the block holds one ON, naming its watcher.
    if child.context == .signal && !first.watcherSeen {
      report(
        "missing-watcher", "A SIGNAL block names its watcher with one ON line.",
        at: node.location)
    }
    bound.branches = node.branches.map { branch in
      var next = child
      return bindBody(branch.body, in: &next, depth: depth + 1)
    }
  }

  /// Checks a keyword's node is one its context takes, and moves the frame past it. A
  /// node its context doesn't take isn't counted in its order (a `PARAM` after it is
  /// still first), and its words aren't read, so it's reported once.
  mutating func accept(_ keyword: Keyword, _ node: Node, in frame: inout Frame) -> Bool {
    // docs/extensions/extension-points.md § "Its options" - a runner can't declare an
    // option RUN or START has (reserved-option).
    if keyword.name == "PARAM", let refusal = frame.paramRefusal(ParamLine(node)) {
      report(refusal.check, "\(refusal.message).", at: node.location)
      return false
    }
    let refusal = frame.refusal(of: keyword, node)
    if let refusal {
      report("wrong-context", "\(refusal).", at: node.location)
      return false
    }
    if frame.context == .handler && frame.point == "INSTRUCTION", !decideBody(keyword, node) {
      return false
    }
    if keyword.name != "PARAM" { frame.signatureOpen = false }
    if frame.context == .signal && keyword.name == "PARAM" { frame.paramsSeen = true }
    if frame.context == .signal && keyword.words[0] == "ON" {
      frame.watcherSeen = true
      // docs/wrapp/instructions/signal.md § "SIGNAL" - nothing would arm it.
      if keyword.name == "ON MANUAL TRIGGER" && frame.paramsSeen {
        report(
          "manual-trigger-with-params",
          "A MANUAL TRIGGER signal takes no PARAMs: nothing would arm it.", at: node.location)
      }
    }
    return true
  }

  /// Whether a node with a keyword of the language is a custom instruction's use instead:
  /// one of its name the file can use, where the keyword isn't taken. `PARAM` is always
  /// the language's (docs/wrapp/blocks-and-scope.md § "Body contexts").
  func usesCustom(_ keyword: Keyword, in frame: Frame) -> Bool {
    keyword.words.count == 1 && keyword.name != "PARAM" && custom[keyword.name] != nil
      && !frame.takes(keyword)
  }

  /// The form a node is: one opening a body if it has one, by its words.
  static func form(of keyword: Keyword, _ node: Node, named: Bool) -> KeywordForm {
    var rest: [String] = node.items.map { item in
      switch item {
      case .option(let option): "--" + option.name
      case .word(let word): word.text
      }
    }
    if !named && keyword.namesFirst { rest.insert("_", at: 0) }
    let opens = node.body != nil
    let candidates = keyword.forms.filter { $0.opensBody == opens }
    return candidates.first { $0.matches(rest) } ?? candidates.first ?? keyword.form(for: rest)
  }

  /// `RETURN`: its own `--kind`, then a handle's name, the node it returns, read as that
  /// node with its name left out, or a use of an instruction that returns one
  /// (docs/wrapp/instructions/return.md § "RETURN").
  mutating func bindReturn(
    _ node: Node, words: [String], frame: inout Frame, into bound: inout BoundStatement
  ) -> BodyRule {
    let own = words.dropFirst().prefix { $0.hasPrefix("--") }
    let returned = Array(words.dropFirst(1 + own.count))
    bound.meaning = .keyword(.returnHandle)
    guard accept(.returnHandle, node, in: &frame) else {
      return KeywordTable.keyword(startingWith: returned)?.body ?? .none
    }
    for option in own where !option.hasPrefix("--KIND=") {
      let name = option.dropFirst(2).prefix { $0 != "=" }.lowercased()
      report("unknown-option", "RETURN has no option --\(name)", at: node.location)
    }
    // A custom instruction named like a keyword not taken here is a use, as anywhere else.
    guard let keyword = KeywordTable.keyword(startingWith: returned),
      !usesCustom(keyword, in: frame)
    else {
      returnHandleOrUse(node, into: &bound)
      return .none
    }
    checkNameTaken(by: keyword, at: node.location)
    bound.returned = keyword
    var form = Self.form(of: keyword, node, named: false)
    if keyword.namesFirst, let name = form.slots.firstIndex(where: { $0.role == .argument }) {
      form.slots.remove(at: name)
    }
    bound.form = form
    (bound.options, bound.arguments) = bindSlots(node, keyword: keyword, form: form)
    return keyword.body
  }

  /// `RETURN [--kind=<kind>] <handle>`, or `RETURN [--kind=<kind>] <INSTRUCTION> …`, a
  /// use of a custom or module instruction, its own `--kind` coming before it.
  private mutating func returnHandleOrUse(_ node: Node, into bound: inout BoundStatement) {
    guard let first = node.items.firstIndex(where: { if case .word = $0 { true } else { false } }),
      case .word(let word) = node.items[first]
    else {
      report("wrong-argument-count", "RETURN needs what it returns", at: node.location)
      return
    }
    let name = word.text.uppercased()
    let isHandle = word.literal.map { bodyHandles.last?.contains($0) ?? false } ?? false
    if !isHandle, custom[name] != nil || (name.contains("::") && usesModules) {
      var own = node
      own.items = Array(node.items[..<first])
      (bound.options, _) = bindSlots(
        own, keyword: .returnHandle, form: KeywordForm(slots: [.option("kind")]))
      var use = node
      use.keyword = word.text
      use.items = Array(node.items[(first + 1)...])
      use.location = word.location
      bound.returnedUse = use
      var frame = Frame(context: .handler)
      _ = bindUse(use, in: &frame, into: &bound, checkingContext: false)
      return
    }
    let form = Keyword.returnHandle.forms[0]
    bound.form = form
    (bound.options, bound.arguments) = bindSlots(node, keyword: .returnHandle, form: form)
  }

  /// A line whose keyword isn't the language's: a registered instruction's use, one
  /// nothing can check yet, or an unknown keyword.
  mutating func bindUse(
    _ node: Node, in frame: inout Frame, into bound: inout BoundStatement, checkingContext: Bool
  ) -> BoundStatement.Meaning {
    let name = node.keyword.uppercased()
    if name.hasPrefix("REGISTER ") || name == "REGISTER" {
      report(
        "unknown-instruction",
        "\(node.keyword) isn't an extension point: REGISTER takes INSTRUCTION, UNPACKER, "
          + "PATH-SCHEME, EDITOR, COMMAND-RUNNER, MOUNT-TYPE, TOOL, WATCHABLE or KIND",
        at: node.location)
      return .unknown
    }
    let custom = self.custom[name]
    let isModules = name.contains("::") && usesModules
    guard custom != nil || isModules else {
      report(
        "unknown-instruction",
        "\(node.keyword) isn't an instruction this wrappa knows: "
          + "if it's a newer wrappa's, this one can't support it and needs updating",
        at: node.location)
      return .unknown
    }
    // docs/extensions/protocol/actions.md § "Signatures" - a code instruction's
    // `used-in` expands to the contexts it may be written in: build to the top level, a
    // stage and a handler, launch to a launch.
    let contexts: Set<BodyContext> =
      switch custom?.mode {
      case .launch?: BodyContext.launches.union([.handler])
      case .build? where custom?.code != nil: BodyContext.buildSteps.union([.handler])
      default: Keyword.anywhereSteps
      }
    let use = Keyword(
      name: name,
      contexts: contexts,
      forms: [KeywordForm(slots: custom?.slots ?? [], named: custom?.returns ?? true)])
    if checkingContext {
      guard accept(use, node, in: &frame) else { return .custom(name) }
    }
    guard let slots = custom?.slots else {
      let reason =
        switch custom?.code {
        case .failed?: "its REGISTER failed"
        case .unsigned(_, let problem)?: "its program gave no signature: \(problem.message)"
        default: isModules ? "its module wasn't read" : "its program gave no signature"
        }
      unchecked.append(UncheckedUse(keyword: node.keyword, reason: reason, location: node.location))
      return .unchecked(name)
    }
    let form = KeywordForm(slots: slots, named: custom?.returns ?? true)
    bound.form = form
    (bound.options, bound.arguments) = bindSlots(node, keyword: use, form: form)
    return .custom(name)
  }
}

extension [Node] {
  /// Whether a node here, or in any body or branch below, satisfies a test.
  /// It goes no deeper than binding does.
  func anySatisfies(depth: Int = 0, _ test: (Node) -> Bool) -> Bool {
    contains { node in
      guard !test(node) else { return true }
      guard depth < Binder.deepest else { return false }
      return (node.body ?? []).anySatisfies(depth: depth + 1, test)
        || node.branches.contains { $0.body.anySatisfies(depth: depth + 1, test) }
    }
  }
}

/// Work that recurses as deep as what it reads nests, run on a thread of its own with a
/// stack deep enough for it: a task's stack is too small for blocks or expressions nested
/// as deep as wrappa reads them (64).
enum DeepStack {
  static func run<T>(_ body: @escaping () -> T) -> T {
    let box = Box(body)
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
      box.result = box.body?()
      box.body = nil
      done.signal()
    }
    thread.stackSize = 64 << 20
    thread.start()
    done.wait()
    // The thread has set it before signalling.
    return box.result!
  }

  /// Hands the work to its thread, and its result back.
  private final class Box<T>: @unchecked Sendable {
    var body: (() -> T)?
    var result: T?

    init(_ body: @escaping () -> T) {
      self.body = body
    }
  }
}
