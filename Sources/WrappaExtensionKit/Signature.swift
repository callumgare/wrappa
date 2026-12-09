/// Where a code instruction may be used (docs/extensions/executable-handlers.md § "Where it can be used").
public enum Use: String, Sendable, Hashable, CaseIterable {
  case build, launch
}

/// A code instruction's signature: its options and arguments, where it may be used, and
/// the handle it returns. Derived from its declarations, so it can't drift from what the
/// instruction takes (docs/extensions/executable-handlers.md § "Its signature").
public struct Signature: Sendable {
  /// The instruction's keyword, in upper case.
  public var keyword: String
  package var slots: [SlotDeclaration]
  public var usedIn: Set<Use>
  public var returns: Schema?

  package var options: [SlotDeclaration] { slots.filter { $0.role == .option } }
  package var arguments: [SlotDeclaration] { slots.filter { $0.role != .option } }

  /// Whether the rest of the line after its options is a raw command.
  public var takesRawCommand: Bool { slots.contains { $0.role == .rawCommand } }

  /// The option of a name, if the instruction takes one.
  package func option(named name: String) -> SlotDeclaration? {
    options.first { $0.name == name }
  }

  /// The answer to the protocol's `signature` action
  /// (docs/extensions/extension-protocol.md § "Signatures").
  public var json: JSONValue {
    var properties: [String: JSONValue] = [:]
    var required: [JSONValue] = []
    for option in options {
      var schema = option.schema.json.objectValue ?? [:]
      if option.repeats { schema["wrappa:repeat"] = true }
      if let value = option.defaultValue { schema["default"] = value }
      properties[option.name] = .object(schema)
      if option.required { required.append(.string(option.name)) }
    }
    var arguments: [String: JSONValue] = ["type": "array"]
    let fixed = self.arguments.filter { !$0.variadic && $0.role == .argument }
    arguments["prefixItems"] = .array(fixed.map(\.schema.json))
    arguments["minItems"] = .number(Double(fixed.filter(\.required).count))
    if let variadic = self.arguments.first(where: \.variadic) {
      arguments["items"] = variadic.schema.items?.json ?? [:]
    } else {
      arguments["maxItems"] = .number(Double(fixed.count))
    }
    var signature: [String: JSONValue] = [
      "options": [
        "type": "object", "properties": .object(properties), "required": .array(required),
        "additionalProperties": false,
      ],
      "arguments": .object(arguments),
      "used-in": .array(Use.allCases.filter(usedIn.contains).map { .string($0.rawValue) }),
    ]
    if let returns { signature["returns"] = returns.json }
    return .object(signature)
  }
}

extension WrappaInstruction {
  /// The instruction's signature, read from its declarations.
  public static var signature: Signature {
    let slots = Mirror(reflecting: Self()).children.compactMap {
      ($0.value as? any DeclaredSlot)?.declaration
    }
    return Signature(keyword: keyword, slots: slots, usedIn: usableIn, returns: returns)
  }
}
