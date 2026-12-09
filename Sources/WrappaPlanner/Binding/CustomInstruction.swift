import WrappaExtensionKit
import WrappaSyntax

/// An instruction a Wrappfile registers, `REGISTER INSTRUCTION`: its slots from its
/// `PARAM`s, or none known when its handler is a program, which says its signature
/// (docs/wrappfile/instructions.md § "REGISTER INSTRUCTION").
struct CustomInstruction {
  /// Its slots, or nil for a program's, not asked for yet.
  var slots: [SlotDeclaration]?

  /// Every instruction registered anywhere in a file's nodes, by name in upper case.
  /// Which are in scope where is worked out with scopes (M2c); until then, one registered
  /// anywhere is known everywhere.
  static func registered(in nodes: [Node]) -> [String: CustomInstruction] {
    var found: [String: CustomInstruction] = [:]
    collect(nodes, into: &found)
    return found
  }

  private static func collect(_ nodes: [Node], into found: inout [String: CustomInstruction]) {
    for node in nodes {
      let words = node.keyword.split(separator: " ").map { $0.uppercased() }
      if words == ["REGISTER", "INSTRUCTION"],
        case .word(let name)? = node.items.first(where: {
          if case .word = $0 { true } else { false }
        }),
        let text = name.literal
      {
        found[text.uppercased()] = CustomInstruction(slots: node.body.map(slots(of:)))
      }
      collect(node.body ?? [], into: &found)
      for branch in node.branches { collect(branch.body, into: &found) }
    }
  }

  /// The slots a block's `PARAM`s declare (docs/wrappfile/instructions.md § "PARAM"):
  /// without `--option` an argument, in order; with it an option; required unless it has
  /// a default, or is a `bool` option.
  private static func slots(of body: [Node]) -> [SlotDeclaration] {
    body.prefix { $0.keyword.uppercased() == "PARAM" }.compactMap { param in
      var name: String?
      var options: [String: String?] = [:]
      for item in param.items {
        switch item {
        case .word(let word): name = name ?? word.literal
        case .option(let option):
          switch option.value {
          case .word(let word)?: options[option.name] = word.literal
          default: options[option.name] = .some(nil)
          }
        }
      }
      guard let name else { return nil }
      let schema = kind(options["kind"].flatMap { $0 })
      let isOption = options["option"].map { $0 == nil || $0 == "true" } ?? false
      let required = options["default"] == nil && !(isOption && schema.type == "boolean")
      return SlotDeclaration(
        role: isOption ? .option : .argument, name: name, schema: schema, required: required)
    }
  }

  /// A kind's schema, for checking a value written out; a kind named by a module, or one
  /// not written out, takes any value until kinds are read (M2b).
  private static func kind(_ name: String?) -> Schema {
    switch name {
    case nil, "text": return .text
    case "number": return .number
    case "integer": return .integer
    case "bool": return .bool
    case "list": return .list(of: .any)
    case "object": return .object
    case let name?:
      if let meaning = Schema.Meaning(rawValue: name) { return .text(meaning) }
      if let handle = Schema.HandleKind(rawValue: name) { return .handle(handle) }
      return .any
    }
  }
}
