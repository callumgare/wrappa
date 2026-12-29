import WrappaExtensionKit
import WrappaSyntax

/// An instruction a `.wap` file registers, `REGISTER INSTRUCTION`: its slots from its
/// `PARAM`s, or none known when its handler is a program, which says its signature
/// (docs/wrapp/instructions/register.md § "REGISTER INSTRUCTION").
struct CustomInstruction {
  /// Its slots, or nil for a program's, not asked for yet.
  var slots: [SlotDeclaration]?
  /// Whether its body returns a handle, which a use names with `AS`
  /// (docs/wrapp/instructions/return.md § "RETURN"); a program's may.
  var returns = true
  /// Whether its body makes it a build's only or a launch's only, or nil for either.
  var mode: Mode?
  /// Its body, as written.
  var body: [Node] = []
  /// A code instruction's registration: its program and the signature it gave; nil for
  /// a block's (docs/extensions/executable-handlers.md § "Code instructions").
  var code: CodeRegistration?
  /// Where its `REGISTER INSTRUCTION` is.
  var location: SourceLocation?

  /// Every instruction registered anywhere in a file's nodes, by name in upper case.
  /// Which are in scope where is worked out with scopes (M2c); until then, one registered
  /// anywhere is known everywhere.
  static func registered(
    in nodes: [Node], code: (Node) -> CodeRegistration? = { _ in nil }
  ) -> [String: CustomInstruction] {
    var found: [String: CustomInstruction] = [:]
    collect(nodes, into: &found, depth: 0, code: code)
    let modes = modes(of: found.filter { $0.value.code == nil }.mapValues(\.body))
    for name in found.keys {
      if let signature = found[name]?.code?.signature {
        // docs/extensions/protocol/actions.md § "Signatures" - `used-in` says where it
        // may be written: build, launch or both.
        found[name]?.mode =
          signature.usedIn == [.build] ? .build : signature.usedIn == [.launch] ? .launch : nil
      } else {
        found[name]?.mode = modes[name]
      }
    }
    return found
  }

  /// It goes no deeper than binding does.
  private static func collect(
    _ nodes: [Node], into found: inout [String: CustomInstruction], depth: Int,
    code: (Node) -> CodeRegistration?
  ) {
    guard depth <= Binder.deepest else { return }
    for node in nodes {
      let words = node.keyword.split(separator: " ").map { $0.uppercased() }
      if words == ["REGISTER", "INSTRUCTION"],
        case .word(let name)? = node.items.first(where: {
          if case .word = $0 { true } else { false }
        }),
        let text = name.literal
      {
        if node.body == nil, let registration = code(node) {
          let signature = registration.signature
          found[text.uppercased()] = CustomInstruction(
            slots: signature?.slots, returns: signature.map { $0.returns != nil } ?? true,
            code: registration)
        } else {
          found[text.uppercased()] = CustomInstruction(
            slots: node.body.map(slots(of:)),
            returns: node.body.map { Self.returns(in: $0) } ?? true, body: node.body ?? [])
        }
        found[text.uppercased()]?.location = node.location
      }
      collect(node.body ?? [], into: &found, depth: depth + 1, code: code)
      for branch in node.branches {
        collect(branch.body, into: &found, depth: depth + 1, code: code)
      }
    }
  }

  /// The slots a block's `PARAM`s declare (docs/wrapp/instructions/param.md § "PARAM"):
  /// without `--option` an argument, in order; with it an option; required unless it has
  /// a default, or is a `bool` option.
  private static func slots(of body: [Node]) -> [SlotDeclaration] {
    body.prefix { $0.keyword.uppercased() == "PARAM" }.compactMap { node in
      let line = ParamLine(node)
      guard let name = line.name else { return nil }
      let options = line.options
      let schema = kind(options["kind"].flatMap { $0 })
      let isOption = options["option"].map { $0 == nil || $0 == "true" } ?? false
      let required = options["default"] == nil && !(isOption && schema.type == "boolean")
      return SlotDeclaration(
        role: isOption ? .option : .argument, name: name, schema: schema, required: required)
    }
  }

  /// A kind's schema, for checking a value written out (docs/wrapp/types.md § "Kinds");
  /// one a `REGISTER KIND` declares takes any value here, as which it is depends on where
  /// the instruction is defined, and is checked, with the options beside `--kind`, when
  /// the use is planned.
  private static func kind(_ name: String?) -> Schema {
    guard let name else { return .text }
    if case .schema(let schema) = Kinds.named(name) { return schema }
    return .any
  }
}

extension CustomInstruction {
  /// The kind of handle a use of an instruction returns, by its name as written, read from
  /// its body as written, or a code instruction's signature; nil when it can't be told
  /// (docs/wrapp/instructions/return.md § "RETURN" - what the instruction returns is worked
  /// out from its `RETURN`). A module's instruction's own uses are found through the
  /// module's name first.
  static func returnedKind(of name: String, in custom: [String: CustomInstruction]) -> String? {
    var known: [String: String?] = [:]
    return returnedKind(of: name, in: custom, known: &known, depth: 0)
  }

  /// What each instruction returns, by its name in upper case, each worked out once; those
  /// whose kind can't be told are left out.
  static func returnedKinds(in custom: [String: CustomInstruction]) -> [String: String] {
    var known: [String: String?] = [:]
    for name in custom.keys.sorted() {
      _ = returnedKind(of: name, in: custom, known: &known, depth: 0)
    }
    return known.compactMapValues { $0 }
  }

  /// The same, each instruction's worked out once: `known` holds what's found by its key,
  /// and nil while it's being worked out, so a cycle, which `recursive-instruction`
  /// reports, can't be told rather than recursing.
  private static func returnedKind(
    of name: String, in custom: [String: CustomInstruction], known: inout [String: String?],
    depth: Int
  ) -> String? {
    let key = name.uppercased()
    if let found = known[key] { return found }
    guard depth < Binder.deepest, let instruction = custom[key] else { return nil }
    if let code = instruction.code {
      let found = code.signature?.returns?.handleKind?.rawValue
      known[key] = .some(found)
      return found
    }
    known[key] = .some(nil)
    let front = key.range(of: "::", options: .backwards).map { String(key[..<$0.upperBound]) }
    let found = returnedKind(ofBody: instruction.body) { inner in
      let prefixed = (front ?? "") + inner.uppercased()
      return returnedKind(
        of: custom[prefixed] != nil ? prefixed : inner, in: custom, known: &known,
        depth: depth + 1)
    }
    known[key] = .some(found)
    return found
  }

  /// The kind of handle a body as written returns: its first `RETURN`'s own `--kind`, the
  /// node it makes, what the body declares under the name it gives, or the instruction it
  /// uses. Nil when it can't be told, a name the body declares as two kinds of node
  /// included (`ambiguous-return`, which binding reports).
  static func returnedKind(ofBody body: [Node], useKind: (String) -> String?) -> String? {
    func kind(of node: Node) -> String? {
      let words = node.keyword.split(separator: " ").map { $0.uppercased() }
      if let stated = Binder.statedKind(node) { return stated }
      if let made = words.dropFirst().first(where: { !$0.hasPrefix("--") }) {
        return Binder.handleKind(madeBy: node, made)
      }
      guard let name = node.firstPlainWord?.literal else { return nil }
      var kinds: [String] = []
      Binder.declaredKinds(of: name, in: body, into: &kinds, useKind: useKind, depth: 0)
      return kinds.isEmpty ? useKind(name) : kinds.count == 1 ? kinds[0] : nil
    }
    func walk(_ nodes: [Node], depth: Int) -> String?? {
      guard depth <= Binder.deepest else { return nil }
      for node in nodes {
        let keyword = node.keyword.uppercased()
        if keyword == "RETURN" || keyword.hasPrefix("RETURN ") { return .some(kind(of: node)) }
        if keyword.hasPrefix("REGISTER") { continue }
        for inner in [node.body ?? []] + node.branches.map(\.body) {
          if let found = walk(inner, depth: depth + 1) { return found }
        }
      }
      return nil
    }
    return walk(body, depth: 0).flatMap { $0 }
  }

  /// Whether a body has a `RETURN`, as its last node or in its `IF`s' branches.
  static func returns(in body: [Node], depth: Int = 0) -> Bool {
    guard depth <= Binder.deepest else { return false }
    return body.contains { node in
      let keyword = node.keyword.uppercased()
      if keyword == "RETURN" || keyword.hasPrefix("RETURN ") { return true }
      guard keyword == "IF" else { return false }
      return ([node.body ?? []] + node.branches.map(\.body)).contains {
        returns(in: $0, depth: depth + 1)
      }
    }
  }
}

extension CustomInstruction {
  /// Where an instruction's body lets it be used: a build only, a launch only, or either.
  enum Mode: Sendable {
    case build, launch
  }

  /// A keyword's line's: a build's only, a launch's only, or nil when both take it.
  static func mode(of keyword: Keyword) -> Mode? {
    if ["PARAM", "RETURN"].contains(keyword.name) { return nil }
    let build = keyword.contexts.contains(.handler) || keyword.contexts.contains(.stage)
    let launch = keyword.contexts.contains(.launch)
    if build && !launch { return .build }
    if launch && !build { return .launch }
    return nil
  }

  /// Each instruction's mode, from its body's lines and the instructions it uses.
  /// Each is worked out once, either included: `known` holds it, and nil while it's being
  /// worked out, so a cycle, which `recursive-instruction` reports, ends there.
  static func modes(of bodies: [String: [Node]]) -> [String: Mode] {
    var known: [String: Mode?] = [:]
    func mode(_ name: String) -> Mode? {
      if let found = known[name] { return found }
      guard let body = bodies[name] else { return nil }
      known[name] = .some(nil)
      let found = mode(in: body, depth: 0)
      known[name] = .some(found)
      return found
    }
    func mode(in nodes: [Node], depth: Int) -> Mode? {
      guard depth <= Binder.deepest else { return nil }
      for node in nodes {
        let words = node.keyword.split(separator: " ").map { $0.uppercased() }
        if let keyword = KeywordTable.keyword(startingWith: words) {
          if let found = Self.mode(of: keyword) { return found }
          if keyword.words[0] == "REGISTER" { continue }
        } else if let found = mode(node.keyword.uppercased()) {
          return found
        }
        for body in [node.body ?? []] + node.branches.map(\.body) {
          if let found = mode(in: body, depth: depth + 1) { return found }
        }
      }
      return nil
    }
    for name in bodies.keys { _ = mode(name) }
    return known.compactMapValues { $0 }
  }
}
