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

  /// Every instruction registered anywhere in a file's nodes, by name in upper case.
  /// Which are in scope where is worked out with scopes (M2c); until then, one registered
  /// anywhere is known everywhere.
  static func registered(in nodes: [Node]) -> [String: CustomInstruction] {
    var found: [String: CustomInstruction] = [:]
    collect(nodes, into: &found, depth: 0)
    return found
  }

  /// It goes no deeper than binding does.
  private static func collect(
    _ nodes: [Node], into found: inout [String: CustomInstruction], depth: Int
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
        found[text.uppercased()] = CustomInstruction(
          slots: node.body.map(slots(of:)), returns: node.body.map { Self.returns(in: $0) } ?? true)
      }
      collect(node.body ?? [], into: &found, depth: depth + 1)
      for branch in node.branches { collect(branch.body, into: &found, depth: depth + 1) }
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
  /// a kind named by a module takes any value until modules are read (M2c), and the
  /// options beside `--kind` are read when custom instructions are planned (M2d).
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
