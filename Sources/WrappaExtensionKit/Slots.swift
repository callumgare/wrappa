import Foundation

/// A Swift type an option or argument can hold, and the kind it gives the slot
/// (docs/extensions/swift-handlers.md § "What it takes, and where it's used": `String` is `text`,
/// `Int` is `integer`, `Double` is `number`, `Bool` is `bool`, an array a `list`).
public protocol SlotValue: Sendable {
  /// The slot's kind, when the declaration doesn't give one.
  static var schema: Schema { get }
  /// The value from JSON already checked against the slot's schema.
  init?(json: JSONValue)
  /// The value as JSON.
  var json: JSONValue { get }
}

extension String: SlotValue {
  public static var schema: Schema { .text }
  public init?(json: JSONValue) {
    guard let string = json.stringValue else { return nil }
    self = string
  }
  public var json: JSONValue { .string(self) }
}

extension Int: SlotValue {
  public static var schema: Schema { .integer }
  public init?(json: JSONValue) {
    guard let int = json.intValue else { return nil }
    self = int
  }
  public var json: JSONValue { .number(Double(self)) }
}

extension Double: SlotValue {
  public static var schema: Schema { .number }
  public init?(json: JSONValue) {
    guard let number = json.numberValue else { return nil }
    self = number
  }
  public var json: JSONValue { .number(self) }
}

extension Bool: SlotValue {
  public static var schema: Schema { .bool }
  public init?(json: JSONValue) {
    guard let bool = json.boolValue else { return nil }
    self = bool
  }
  public var json: JSONValue { .bool(self) }
}

extension JSONValue: SlotValue {
  public static var schema: Schema { .any }
  public init?(json: JSONValue) { self = json }
  public var json: JSONValue { self }
}

extension Array: SlotValue where Element: SlotValue {
  public static var schema: Schema { .list(of: Element.schema) }
  public init?(json: JSONValue) {
    guard let array = json.arrayValue else { return nil }
    var items: [Element] = []
    for item in array {
      guard let element = Element(json: item) else { return nil }
      items.append(element)
    }
    self = items
  }
  public var json: JSONValue { .array(map(\.json)) }
}

/// What an option or argument declares, read by reflection to make the signature.
package struct SlotDeclaration: Sendable {
  package enum Role: Sendable { case option, argument, rawCommand }
  package var role: Role
  /// The option's name as written (`default-id`), or the argument's.
  package var name: String
  package var schema: Schema
  /// Whether it must be given: no default, and not a `bool` option.
  package var required: Bool
  /// For an option: whether it may be given more than once, each giving an item.
  package var repeats: Bool
  /// For an argument: whether it takes every argument left.
  package var variadic: Bool
  package var defaultValue: JSONValue?
  /// For an option of wrappa's own: whether a `.wap` file writes it. One that isn't is given
  /// only by a handler's answer (docs/extensions/protocol/actions.md § "Statements").
  package var isWritten: Bool

  package init(
    role: Role, name: String, schema: Schema, required: Bool, repeats: Bool = false,
    variadic: Bool = false, defaultValue: JSONValue? = nil, isWritten: Bool = true
  ) {
    self.role = role
    self.name = name
    self.schema = schema
    self.required = required
    self.repeats = repeats
    self.variadic = variadic
    self.defaultValue = defaultValue
    self.isWritten = isWritten
  }
}

/// Where a declared slot's value is kept, shared by every copy of its property wrapper,
/// so a value set while decoding a use is the one `body` reads.
package final class SlotBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: JSONValue?
  private var unknown = false

  package init() {}

  package var value: JSONValue? {
    get { lock.withLock { stored } }
    set { lock.withLock { stored = newValue } }
  }

  /// Whether its value is only known later: `{"unknown": "<source text>"}`, given in
  /// `lint`, or for a launch's use when it's planned
  /// (docs/extensions/protocol/actions.md § "The `lint` phase").
  package var isUnknown: Bool {
    get { lock.withLock { unknown } }
    set { lock.withLock { unknown = newValue } }
  }

  /// What a declared property reads: its value, or, for one not known yet, a stand-in,
  /// the read noted so the check ends (``UnknownReads``).
  func read<Value>(
    _ name: String, fallback: Value?, decode: (JSONValue) -> Value?
  ) -> Value? {
    let (json, unknown) = lock.withLock { (stored, self.unknown) }
    if unknown {
      UnknownReads.note(name)
      if let fallback { return fallback }
      // A stand-in of its kind, never seen: the check ends at the next declaration.
      let standIns: [JSONValue] = [[], "", 0, false, [:], .null]
      return standIns.lazy.compactMap(decode).first
    }
    return json.flatMap(decode) ?? fallback
  }
}

/// The values not known yet that a body read while it was asked, which end the check:
/// in `lint`, the use can't be checked without planning; in `plan`, a step or call can't
/// hold one (docs/extensions/swift-handlers.md § "When it's planned, built and linted").
package final class UnknownReads: @unchecked Sendable {
  @TaskLocal package static var current: UnknownReads?

  private let lock = NSLock()
  private var read: [String] = []

  package init() {}

  /// The options and arguments read, by name, in order.
  package var names: [String] { lock.withLock { read } }

  /// Notes a read, and cancels the task reading, so the body stops at its next
  /// declaration.
  static func note(_ name: String) {
    guard let current else { return }
    current.lock.withLock { current.read.append(name) }
    withUnsafeCurrentTask { $0?.cancel() }
  }
}

/// A slot a property wrapper declares.
package protocol DeclaredSlot {
  var declaration: SlotDeclaration { get }
  var box: SlotBox { get }
}

/// An option of a code instruction: `--name` or `--name=<value>`.
///
/// Its name is given, as a `.wap` file writes it (`--default-id`), and its kind comes from
/// its Swift type unless `kind` gives one (`.text(.checksum)`). An optional property is an
/// option that may be left out; a property with a default, one that takes it when left
/// out; a `Bool`, one given bare for `true`. `repeats` makes an array option one given
/// as many times as needed, each giving an item.
@propertyWrapper
public struct Option<Value: Sendable>: DeclaredSlot, Sendable {
  package let declaration: SlotDeclaration
  package let box = SlotBox()
  private let fallback: Value?
  private let decode: @Sendable (JSONValue) -> Value?

  public var wrappedValue: Value {
    if let value = box.read("--" + declaration.name, fallback: fallback, decode: decode) {
      return value
    }
    fatalError("option --\(declaration.name) read before it was given")
  }

  /// An option with a default.
  public init(wrappedValue: Value, name: String, kind: Schema? = nil) where Value: SlotValue {
    declaration = SlotDeclaration(
      role: .option, name: name, schema: kind ?? Value.schema, required: false,
      repeats: false, variadic: false, defaultValue: wrappedValue.json)
    fallback = wrappedValue
    decode = { Value(json: $0) }
  }

  /// An option that must be given.
  public init(name: String, kind: Schema? = nil) where Value: SlotValue {
    declaration = SlotDeclaration(
      role: .option, name: name, schema: kind ?? Value.schema, required: true,
      repeats: false, variadic: false, defaultValue: nil)
    fallback = nil
    decode = { Value(json: $0) }
  }

  /// An option that may be left out.
  public init<Wrapped: SlotValue>(name: String, kind: Schema? = nil)
  where Value == Wrapped? {
    declaration = SlotDeclaration(
      role: .option, name: name, schema: kind ?? Wrapped.schema, required: false,
      repeats: false, variadic: false, defaultValue: nil)
    fallback = .some(nil)
    decode = { Wrapped(json: $0) }
  }

  /// An option no `.wap` file writes, given only by a handler's answer, as many times as
  /// needed.
  package init(name: String, answered kind: Schema) where Value == [JSONValue] {
    declaration = SlotDeclaration(
      role: .option, name: name, schema: .list(of: kind), required: false, repeats: true,
      isWritten: false)
    fallback = []
    decode = { [JSONValue](json: $0) }
  }

  /// An option given as many times as needed, each giving one item of `kind`.
  public init<Element: SlotValue>(name: String, repeating kind: Schema? = nil)
  where Value == [Element] {
    declaration = SlotDeclaration(
      role: .option, name: name, schema: .list(of: kind ?? Element.schema), required: false,
      repeats: true, variadic: false, defaultValue: nil)
    fallback = []
    decode = { [Element](json: $0) }
  }
}

/// An argument of a code instruction, in order. Its kind comes from its Swift type
/// unless `kind` gives one. An optional property is an argument that may be left out;
/// `variadic` takes every argument left, as an array.
@propertyWrapper
public struct Argument<Value: Sendable>: DeclaredSlot, Sendable {
  package let declaration: SlotDeclaration
  package let box = SlotBox()
  private let fallback: Value?
  private let decode: @Sendable (JSONValue) -> Value?

  public var wrappedValue: Value {
    if let value = box.read(declaration.name, fallback: fallback, decode: decode) {
      return value
    }
    fatalError("argument \(declaration.name) read before it was given")
  }

  /// An argument that must be given.
  public init(name: String, kind: Schema? = nil) where Value: SlotValue {
    declaration = SlotDeclaration(
      role: .argument, name: name, schema: kind ?? Value.schema, required: true,
      repeats: false, variadic: false, defaultValue: nil)
    fallback = nil
    decode = { Value(json: $0) }
  }

  /// An argument that may be left out.
  public init<Wrapped: SlotValue>(name: String, kind: Schema? = nil) where Value == Wrapped? {
    declaration = SlotDeclaration(
      role: .argument, name: name, schema: kind ?? Wrapped.schema, required: false,
      repeats: false, variadic: false, defaultValue: nil)
    fallback = .some(nil)
    decode = { Wrapped(json: $0) }
  }

  /// Every argument left, each of `kind`.
  public init<Element: SlotValue>(name: String, variadic kind: Schema? = nil)
  where Value == [Element] {
    declaration = SlotDeclaration(
      role: .argument, name: name, schema: .list(of: kind ?? Element.schema), required: false,
      repeats: false, variadic: true, defaultValue: nil)
    fallback = []
    decode = { [Element](json: $0) }
  }
}

/// A raw command, the rest of the line handed to the shell as written: `RUN`'s and
/// `START`'s only (docs/wrapp/syntax.md § "A raw command"). Not offered to third
/// parties, whose arguments are words.
@propertyWrapper
package struct RawCommandArgument: DeclaredSlot, Sendable {
  package let declaration = SlotDeclaration(
    role: .rawCommand, name: "command", schema: .any, required: true, repeats: false,
    variadic: false, defaultValue: nil)
  package let box = SlotBox()

  package init() {}

  package var wrappedValue: RawCommand {
    guard let json = box.value, let command = RawCommand(json: json) else {
      fatalError("the command read before it was given")
    }
    return command
  }
}
