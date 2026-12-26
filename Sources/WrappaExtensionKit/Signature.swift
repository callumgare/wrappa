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
  /// The events its work may trigger.
  public var events: [InstructionEvent] = []

  package var options: [SlotDeclaration] { slots.filter { $0.role == .option } }
  package var arguments: [SlotDeclaration] { slots.filter { $0.role != .option } }

  /// Whether the rest of the line after its options is a raw command.
  public var takesRawCommand: Bool { slots.contains { $0.role == .rawCommand } }

  /// The option of a name, if the instruction takes one.
  package func option(named name: String) -> SlotDeclaration? {
    options.first { $0.name == name }
  }

  /// The answer to the protocol's `signature` action
  /// (docs/extensions/protocol/actions.md § "Signatures").
  public var json: JSONValue {
    var signature: [String: JSONValue] = [
      "options": optionsSchema, "arguments": argumentsSchema,
      "used-in": .array(Use.allCases.filter(usedIn.contains).map { .string($0.rawValue) }),
    ]
    if let returns { signature["returns"] = returns.json }
    if !events.isEmpty {
      signature["events"] = .object(
        Dictionary(events.map { ($0.name, $0.schema) }, uniquingKeysWith: { first, _ in first }))
    }
    return .object(signature)
  }

  /// Its options, an object with a property for each: also a mount type's `settings`.
  package var optionsSchema: JSONValue {
    var properties: [String: JSONValue] = [:]
    var required: [JSONValue] = []
    for option in options {
      var schema = option.schema.json.objectValue ?? [:]
      if option.repeats { schema["wrappa:repeat"] = true }
      if let value = option.defaultValue { schema["default"] = value }
      properties[option.name] = .object(schema)
      if option.required { required.append(.string(option.name)) }
    }
    // docs/wrapp/types.md § "The JSON form" - a schema is a document of its own, the
    // `$defs` its slots bring at its root.
    return Schema(json: [
      "type": "object", "properties": .object(properties), "required": .array(required),
      "additionalProperties": false,
    ]).hoistingDefs().json
  }

  /// Its arguments, a list of each in order.
  package var argumentsSchema: JSONValue {
    var arguments: [String: JSONValue] = ["type": "array"]
    let fixed = self.arguments.filter { !$0.variadic && $0.role == .argument }
    arguments["prefixItems"] = .array(fixed.map(\.schema.json))
    arguments["minItems"] = .number(Double(fixed.filter(\.required).count))
    if let variadic = self.arguments.first(where: \.variadic) {
      arguments["items"] = variadic.schema.items?.json ?? [:]
    } else {
      arguments["maxItems"] = .number(Double(fixed.count))
    }
    return Schema(json: .object(arguments)).hoistingDefs().json
  }

  /// Slots alone, as a tool's signature has them, for their schemas.
  package init(slots: [SlotDeclaration]) {
    self.init(keyword: "", slots: slots, usedIn: [.build, .launch], returns: nil)
  }

  package init(keyword: String, slots: [SlotDeclaration], usedIn: Set<Use>, returns: Schema?) {
    self.keyword = keyword
    self.slots = slots
    self.usedIn = usedIn
    self.returns = returns
  }

  /// The signature a kit type's declarations make, by the name it's asked under.
  package static func declared(
    by value: Any, name: String, usedIn: Set<Use> = [.build, .launch], returns: Schema? = nil
  ) -> Signature {
    Signature(
      keyword: name, slots: SlotFilling.slots(of: value).map(\.declaration), usedIn: usedIn,
      returns: returns)
  }
}

extension WrappaInstruction {
  /// The instruction's signature, read from its declarations.
  public static var signature: Signature {
    var signature = Signature.declared(
      by: Self(), name: keyword, usedIn: usableIn, returns: returns)
    signature.events = events
    return signature
  }
}
