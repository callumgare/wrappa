import Foundation

/// One use of an instruction, as planned: its options in the order written, each a name
/// and, when given one, a value, and its arguments (docs/extensions/protocol/actions.md
/// § "The actions").
package struct InstructionUse: Sendable, Hashable {
  package struct GivenOption: Sendable, Hashable {
    package var name: String
    package var value: JSONValue?

    package init(name: String, value: JSONValue?) {
      self.name = name
      self.value = value
    }
  }

  package var options: [GivenOption]
  package var arguments: [JSONValue]

  package init(options: [GivenOption], arguments: [JSONValue]) {
    self.options = options
    self.arguments = arguments
  }
}

/// A use that doesn't fit its instruction's signature, with the check that found it
/// (docs/cli.md § "Check ids"), and which option or argument it's about.
package struct UseProblem: Error, Sendable, Equatable {
  package var check: String
  package var message: String
  /// The option's position among the use's options, when it's about one.
  package var option: Int?
  /// The argument's position, when it's about one.
  package var argument: Int?
}

extension WrappaInstruction {
  /// A fresh value of the instruction, its declared options and arguments set from a use,
  /// checked against its signature: each option's name, whether it may be repeated, the
  /// number of arguments, and each value's kind.
  ///
  /// With `unknowns`, a value `{"unknown": "<source text>"}` is taken as one only known
  /// later, unchecked, and reading it ends the body's check
  /// (docs/extensions/protocol/actions.md § "The `lint` phase").
  package static func make(_ use: InstructionUse, unknowns: Bool = false) throws(UseProblems)
    -> Self
  {
    let instruction = Self()
    if let mount = instruction as? any TakesSettings {
      mount.settings.use = use
      try SlotFilling.fill(
        instruction, from: InstructionUse(options: [], arguments: use.arguments),
        unknowns: unknowns, subject: keyword)
      return instruction
    }
    try SlotFilling.fill(instruction, from: use, unknowns: unknowns, subject: keyword)
    return instruction
  }

  /// Whether a value is `{"unknown": "<source text>"}`.
  package static func isUnknown(_ value: JSONValue) -> Bool { SlotFilling.isUnknown(value) }
}

/// An instruction whose options its signature doesn't declare, as something else's
/// signature has them: a `MOUNT`'s are its type's settings
/// (docs/wrapp/instructions/mount.md § "MOUNT").
package protocol TakesSettings: WrappaInstruction {
  var settings: SettingsBox { get }
}

/// The use an instruction that takes settings was made from.
package final class SettingsBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = InstructionUse(options: [], arguments: [])

  package init() {}

  package var use: InstructionUse {
    get { lock.withLock { stored } }
    set { lock.withLock { stored = newValue } }
  }
}

/// Sets a kit type's declared options and arguments from a use, checked against its
/// declarations: an instruction's, and any other kit type's (a tool's, a mount type's
/// settings, a watchable's arguments). `subject` is what messages name it by.
package enum SlotFilling {
  /// The slots a value of a kit type declares, in order.
  package static func slots(of value: Any) -> [any DeclaredSlot] {
    Mirror(reflecting: value).children.compactMap { $0.value as? any DeclaredSlot }
  }

  /// Sets a fresh value's slots from a use.
  package static func fill(
    _ value: Any, from use: InstructionUse, unknowns: Bool = false, subject: String
  ) throws(UseProblems) {
    let slots = slots(of: value)
    var problems: [UseProblem] = []
    setOptions(
      use.options, on: slots.filter { $0.declaration.role == .option }, unknowns: unknowns,
      subject: subject, &problems)
    setArguments(
      use.arguments, on: slots.filter { $0.declaration.role != .option }, unknowns: unknowns,
      subject: subject, &problems)
    if !problems.isEmpty {
      throw UseProblems(problems: problems)
    }
  }

  /// Whether a value is `{"unknown": "<source text>"}`.
  package static func isUnknown(_ value: JSONValue) -> Bool {
    guard case .object(let object) = value, object.count == 1,
      case .string? = object["unknown"]
    else { return false }
    return true
  }

  private static func setOptions(
    _ given: [InstructionUse.GivenOption], on slots: [any DeclaredSlot], unknowns: Bool,
    subject: String, _ problems: inout [UseProblem]
  ) {
    var byName: [String: [(Int, JSONValue?)]] = [:]
    for (index, option) in given.enumerated() {
      guard slots.contains(where: { $0.declaration.name == option.name }) else {
        problems.append(
          UseProblem(
            check: "unknown-option", message: "\(subject) has no option --\(option.name)",
            option: index))
        continue
      }
      byName[option.name, default: []].append((index, option.value))
    }
    for slot in slots {
      let declaration = slot.declaration
      let givings = byName[declaration.name] ?? []
      if givings.isEmpty {
        if declaration.required && declaration.schema.type != "boolean" {
          problems.append(
            UseProblem(
              check: "missing-option", message: "\(subject) needs --\(declaration.name)"))
        }
        continue
      }
      if declaration.repeats {
        let itemSchema = declaration.schema.items ?? .any
        var items: [JSONValue] = []
        for (index, value) in givings {
          if unknowns, let value, isUnknown(value) {
            slot.box.isUnknown = true
            items.append(value)
            continue
          }
          guard let item = optionValue(value, schema: itemSchema, name: declaration.name) else {
            problems.append(bareProblem(declaration.name, index))
            continue
          }
          if let problem = itemSchema.problem(with: item) {
            problems.append(kindProblem("--\(declaration.name)", problem, option: index))
            continue
          }
          items.append(item)
        }
        slot.box.value = .array(items)
        continue
      }
      if givings.count > 1 {
        problems.append(
          UseProblem(
            check: "repeated-option",
            message: "--\(declaration.name) may be given once", option: givings[1].0))
        continue
      }
      let (index, value) = givings[0]
      if unknowns, let value, isUnknown(value) {
        slot.box.isUnknown = true
        slot.box.value = value
        continue
      }
      guard let json = optionValue(value, schema: declaration.schema, name: declaration.name)
      else {
        problems.append(bareProblem(declaration.name, index))
        continue
      }
      if let problem = declaration.schema.problem(with: json) {
        problems.append(kindProblem("--\(declaration.name)", problem, option: index))
        continue
      }
      slot.box.value = json
    }
  }

  /// An option's value; a `bool` option given bare is `true`
  /// (docs/wrapp/types.md § "Booleans given bare"). `nil` for a bare option of
  /// another kind.
  private static func optionValue(_ value: JSONValue?, schema: Schema, name: String)
    -> JSONValue?
  {
    if let value { return value }
    // An option of any kind given bare is `true` too, as `ADD --unpack` is.
    return schema.type == "boolean" || schema.type == nil ? .bool(true) : nil
  }

  private static func bareProblem(_ name: String, _ index: Int) -> UseProblem {
    UseProblem(check: "wrong-kind", message: "--\(name) needs a value", option: index)
  }

  private static func kindProblem(
    _ slot: String, _ problem: String, option: Int? = nil,
    argument: Int? = nil
  ) -> UseProblem {
    UseProblem(
      check: "wrong-kind", message: "\(slot): \(problem)", option: option, argument: argument)
  }

  private static func setArguments(
    _ given: [JSONValue], on slots: [any DeclaredSlot], unknowns: Bool,
    subject: String, _ problems: inout [UseProblem]
  ) {
    var index = 0
    for slot in slots {
      let declaration = slot.declaration
      if declaration.variadic {
        let rest = Array(given[min(index, given.count)...])
        let itemSchema = declaration.schema.items ?? .any
        for (offset, item) in rest.enumerated() {
          if unknowns && isUnknown(item) {
            slot.box.isUnknown = true
            continue
          }
          if let problem = itemSchema.problem(with: item) {
            problems.append(kindProblem(declaration.name, problem, argument: index + offset))
          }
        }
        slot.box.value = .array(rest)
        index = given.count
        continue
      }
      guard index < given.count else {
        if declaration.required {
          problems.append(
            UseProblem(
              check: "wrong-argument-count",
              message: "\(subject) needs \(declaration.name)", argument: index))
        }
        continue
      }
      let value = given[index]
      if unknowns && isUnknown(value) {
        slot.box.isUnknown = true
        slot.box.value = value
      } else if declaration.role == .argument,
        let problem = declaration.schema.problem(with: value)
      {
        problems.append(kindProblem(declaration.name, problem, argument: index))
      } else {
        slot.box.value = value
      }
      index += 1
    }
    if index < given.count {
      problems.append(
        UseProblem(
          check: "wrong-argument-count",
          message:
            "\(subject) takes \(index) argument\(index == 1 ? "" : "s"), given \(given.count)",
          argument: index))
    }
  }
}

/// Every way a use doesn't fit its instruction's signature.
package struct UseProblems: Error, Sendable {
  package var problems: [UseProblem]
}
