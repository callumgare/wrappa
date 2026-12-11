import WrappaExtensionKit
import WrappaSyntax

/// An instruction a Wrappfile registers, `REGISTER INSTRUCTION`: its slots from its
/// `PARAM`s, or none known when its handler is a program, which says its signature
/// (docs/wrappfile/instructions.md § "REGISTER INSTRUCTION").
struct CustomInstruction {
  /// Its slots, or nil for a program's, not asked for yet.
  var slots: [SlotDeclaration]?
  /// Whether its body returns a handle, which a use names with `AS`
  /// (docs/wrappfile/instructions.md § "RETURN"); a program's may.
  var returns = true
  /// Whether its body makes it a build's only or a launch's only, or nil for either.
  var mode: Mode?
  /// Its body, as written.
  var body: [Node] = []
  /// A code instruction's registration: its program and the signature it gave; nil for
  /// a block's (docs/extensions/executable-handlers.md § "Code instructions").
  var code: CodeRegistration?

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
        // docs/extensions/extension-protocol.md § "Signatures" - `used-in` says where it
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
      }
      collect(node.body ?? [], into: &found, depth: depth + 1, code: code)
      for branch in node.branches {
        collect(branch.body, into: &found, depth: depth + 1, code: code)
      }
    }
  }

  /// The slots a block's `PARAM`s declare (docs/wrappfile/instructions.md § "PARAM"):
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

  /// A kind's schema, for checking a value written out (docs/wrappfile/types.md § "Kinds");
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
  static func modes(of bodies: [String: [Node]]) -> [String: Mode] {
    var modes: [String: Mode] = [:]
    func mode(_ name: String, visiting: Set<String>) -> Mode? {
      if let known = modes[name] { return known }
      guard let body = bodies[name], !visiting.contains(name) else { return nil }
      let found = mode(in: body, visiting: visiting.union([name]), depth: 0)
      modes[name] = found
      return found
    }
    func mode(in nodes: [Node], visiting: Set<String>, depth: Int) -> Mode? {
      guard depth <= Binder.deepest else { return nil }
      for node in nodes {
        let words = node.keyword.split(separator: " ").map { $0.uppercased() }
        if let keyword = KeywordTable.keyword(startingWith: words) {
          if let found = Self.mode(of: keyword) { return found }
          if keyword.words[0] == "REGISTER" { continue }
        } else if let found = mode(node.keyword.uppercased(), visiting: visiting) {
          return found
        }
        for body in [node.body ?? []] + node.branches.map(\.body) {
          if let found = mode(in: body, visiting: visiting, depth: depth + 1) { return found }
        }
      }
      return nil
    }
    for name in bodies.keys { _ = mode(name, visiting: []) }
    return modes
  }
}
