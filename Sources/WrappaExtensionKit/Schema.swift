import Foundation

/// What a slot takes, in the schema language's JSON form: a strict subset of JSON
/// Schema 2020-12, with wrappa's own additions prefixed `wrappa:`.
///
/// See docs/wrapp/types.md § "The JSON form".
public struct Schema: Sendable, Hashable {
  /// The schema as JSON.
  public var json: JSONValue

  public init(json: JSONValue) {
    self.json = json
  }

  /// Any value: `--kind=any`.
  public static let any = Schema(json: [:])
  /// Text: `--kind=text`.
  public static let text = Schema(json: ["type": "string"])
  /// A number.
  public static let number = Schema(json: ["type": "number"])
  /// A number with no fraction.
  public static let integer = Schema(json: ["type": "integer"])
  /// `true` or `false`.
  public static let bool = Schema(json: ["type": "boolean"])
  /// An object with any fields.
  public static let object = Schema(json: ["type": "object"])

  /// A list, each item of one kind.
  public static func list(of item: Schema) -> Schema {
    Schema(json: ["type": "array", "items": item.json]).hoistingDefs()
  }

  /// Text with a meaning (docs/wrapp/types.md § "Text with a meaning").
  public static func text(_ meaning: Meaning) -> Schema {
    Schema(json: ["type": "string", "format": .string("wrappa:" + meaning.rawValue)])
  }

  /// A handle of a kind (docs/wrapp/types.md § "Handles").
  public static func handle(_ kind: HandleKind) -> Schema {
    Schema(json: ["wrappa:handle": .string(kind.rawValue)])
  }

  /// Only text matching a regular expression.
  public func pattern(_ regex: String) -> Schema {
    var json = self.json.objectValue ?? [:]
    json["pattern"] = .string(regex)
    return Schema(json: .object(json))
  }

  /// Only these values.
  public func oneOf(_ values: [JSONValue]) -> Schema {
    var json = self.json.objectValue ?? [:]
    json["enum"] = .array(values)
    return Schema(json: .object(json))
  }

  /// The meanings text can have.
  public enum Meaning: String, Sendable, CaseIterable {
    case appRelativePath = "app-relative-path"
    case hostRelativePath = "host-relative-path"
    case anyPath = "any-path"
    case url
    case regex
    case checksum
    case duration
  }

  /// The kinds of handle.
  public enum HandleKind: String, Sendable, CaseIterable {
    case `var`, signal, process, store, lock, stage, mount
  }

  /// The JSON Schema `type`, if it names one: the kind's own, when its `type` is a list
  /// that only adds `"null"` (docs/wrapp/types.md § "The JSON form").
  public var type: String? {
    if let type = json["type"]?.stringValue { return type }
    return json["type"]?.arrayValue?.compactMap(\.stringValue).first { $0 != "null" }
  }

  /// Whether `null` is one of its values besides its kind's: its `type` a list with
  /// `"null"` in it (docs/wrapp/types.md § "A variable's or constant's kind").
  public var admitsNull: Bool {
    json["type"]?.arrayValue?.contains("null") ?? (nullableBranch != nil)
  }

  /// The same kind, admitting `null` too: its `type` a list that adds `"null"`; for a
  /// kind a `$ref` names, which has no `type`, `anyOf` it and `{"type": "null"}`
  /// (docs/wrapp/types.md § "The JSON form").
  public func admittingNull() -> Schema {
    guard var object = json.objectValue else { return self }
    if let type = object["type"]?.stringValue {
      object["type"] = [.string(type), "null"]
      return Schema(json: .object(object))
    }
    guard object["$ref"] != nil else { return self }
    let defs = object.removeValue(forKey: "$defs")
    var result: [String: JSONValue] = ["anyOf": [.object(object), ["type": "null"]]]
    if let defs { result["$defs"] = defs }
    return Schema(json: .object(result))
  }

  /// The kind `anyOf` admits besides `null`, with the root's `$defs`: the one form of
  /// `anyOf` the subset takes, a `$ref`'s kind or `null`
  /// (docs/wrapp/types.md § "The JSON form").
  var nullableBranch: Schema? {
    guard let branches = json["anyOf"]?.arrayValue, branches.count == 2,
      branches[1] == ["type": "null"], branches[0]["$ref"] != nil
    else { return nil }
    return part(branches[0])
  }

  /// The `wrappa:` meaning of text, if it has one.
  public var meaning: Meaning? {
    guard let format = json["format"]?.stringValue, format.hasPrefix("wrappa:") else {
      return nil
    }
    return Meaning(rawValue: String(format.dropFirst("wrappa:".count)))
  }

  /// The kind of handle, if it takes one.
  public var handleKind: HandleKind? {
    json["wrappa:handle"]?.stringValue.flatMap(HandleKind.init(rawValue:))
  }

  /// The schema of a list's items.
  public var items: Schema? { json["items"].map(part) }

  /// Whether a word given to this slot is kept as text rather than read as JSON
  /// (docs/wrapp/types.md § "A value in a word"): text, and text with a meaning.
  public var takesText: Bool { type == "string" }

  /// The keywords the JSON form takes: a strict subset of JSON Schema 2020-12, and
  /// wrappa's own, prefixed `wrappa:` (docs/wrapp/types.md § "The JSON form").
  /// `$ref` names one of the `$defs` at the schema's root, as a slot of a kind a module
  /// declares does; `$defs` is taken only at the root.
  public static let keywords: Set<String> = [
    "type", "items", "properties", "required", "additionalProperties", "enum", "pattern",
    "minimum", "maximum", "minItems", "maxItems", "default", "format", "wrappa:handle", "$ref",
    "anyOf",
  ]

  /// The kinds the schema's `$ref`s name: the `$defs` at its root, by name.
  public var defs: [String: JSONValue] { json["$defs"]?.objectValue ?? [:] }

  /// The name a `$ref` written `#/$defs/<name>` gives, or nil for any other.
  static func referenced(_ ref: JSONValue?) -> String? {
    guard let text = ref?.stringValue, text.hasPrefix("#/$defs/") else { return nil }
    let name = String(text.dropFirst("#/$defs/".count))
    return name.isEmpty || name.contains("/") ? nil : name
  }

  /// A part of the schema (its items' schema, a field's) as a schema of its own: with the
  /// root's `$defs`, so a `$ref` in it still names its kind.
  public func part(_ json: JSONValue) -> Schema {
    let defs = defs
    guard !defs.isEmpty, var object = json.objectValue, object["$defs"] == nil else {
      return Schema(json: json)
    }
    object["$defs"] = .object(defs)
    return Schema(json: .object(object))
  }

  /// The schema a `$ref` names, with the root's `$defs`, or itself; followed as far as
  /// one leads to another, never round a loop. The keywords beside a `$ref` are kept
  /// where the kind it names has none of their own; ``problem(with:)`` applies both in
  /// full, as JSON Schema 2020-12 does. A kind or `null` is its kind.
  public var dereferenced: Schema {
    var schema = nullableBranch ?? self
    var seen: Set<String> = []
    while let name = Self.referenced(schema.json["$ref"]), seen.insert(name).inserted,
      let target = defs[name]
    {
      var merged = target.objectValue ?? [:]
      for (key, value) in schema.json.objectValue ?? [:]
      where key != "$ref" && key != "$defs" && merged[key] == nil {
        merged[key] = value
      }
      schema = part(.object(merged))
    }
    return schema
  }

  /// The first keyword the schema uses that wrappa doesn't support, at any depth: the
  /// subset is strict, so one is an error naming it, never ignored
  /// (docs/wrapp/types.md § "The JSON form"). A `$ref` naming nothing in the root's
  /// `$defs`, or written any other way, is one; so is `$defs` below the root.
  public var unsupportedKeyword: String? {
    guard json.objectValue != nil else { return "a schema that isn't an object" }
    let defs = defs
    for name in defs.keys.sorted() {
      if let unsupported = Self.unsupported(defs[name]!, defs: defs) { return unsupported }
    }
    var root = json.objectValue!
    root["$defs"] = nil
    return Self.unsupported(.object(root), defs: defs)
  }

  private static func unsupported(_ json: JSONValue, defs: [String: JSONValue]) -> String? {
    guard let object = json.objectValue else { return "a schema that isn't an object" }
    if let keyword = object.keys.sorted().first(where: { !Self.keywords.contains($0) }) {
      return keyword
    }
    if let ref = object["$ref"], referenced(ref).flatMap({ defs[$0] }) == nil { return "$ref" }
    // `anyOf` only as a `$ref`'s kind or `null`, beside nothing but a `default`
    // (docs/wrapp/types.md § "The JSON form").
    var nested: [JSONValue] = []
    if let branches = object["anyOf"] {
      guard let list = branches.arrayValue, list.count == 2, list[1] == ["type": "null"],
        list[0]["$ref"] != nil, Set(object.keys).isSubset(of: ["anyOf", "default"])
      else { return "anyOf" }
      nested.append(list[0])
    }
    // `additionalProperties` is a schema, or `false`. (A `nil` here would be JSON's null.)
    if let items = object["items"] { nested.append(items) }
    if let additional = object["additionalProperties"], additional.objectValue != nil {
      nested.append(additional)
    }
    nested += (object["properties"]?.objectValue ?? [:]).sorted { $0.key < $1.key }.map(\.value)
    return nested.lazy.compactMap { unsupported($0, defs: defs) }.first
  }

  /// Why a value doesn't match, or `nil` when it does, naming the kind and the value's.
  /// Checks the kind, `enum`, `pattern`, the bounds, a list's items and an object's
  /// fields; what a meaning requires is checked where the value is resolved. A keyword
  /// it doesn't support is a problem whatever the value.
  /// See docs/wrapp/types.md § "The JSON form" - the subset is strict.
  public func problem(with value: JSONValue) -> String? {
    if let keyword = unsupportedKeyword {
      return "the kind uses \(keyword), which this wrappa doesn't support"
    }
    return checked(value, depth: 0)
  }

  /// Why a value doesn't match, through `$ref`s and the `anyOf` that adds `null`: a `$ref`'s
  /// kind and the keywords beside it both apply, as in JSON Schema 2020-12.
  private func checked(_ value: JSONValue, depth: Int) -> String? {
    if value == .null && admitsNull { return nil }
    if let branch = nullableBranch { return branch.checked(value, depth: depth + 1) }
    guard let name = Self.referenced(json["$ref"]), let target = defs[name], depth < 64 else {
      return check(value, depth: depth)
    }
    if let problem = part(target).checked(value, depth: depth + 1) { return problem }
    var rest = json.objectValue ?? [:]
    rest["$ref"] = nil
    rest["$defs"] = nil
    rest["default"] = nil
    guard !rest.isEmpty else { return nil }
    return part(.object(rest)).check(value, depth: depth)
  }

  /// Why a value doesn't match a schema whose keywords are all supported.
  private func check(_ value: JSONValue, depth: Int) -> String? {
    // A handle is given by its name, bare, and which one it names is resolved where it's
    // planned: docs/wrapp/syntax.md § "Handles and values".
    if let kind = handleKind {
      guard let name = value.stringValue, Schema.isHandleName(name) else {
        return "a \(kind.rawValue) is a handle, written by its name"
      }
      return nil
    }
    if value == .null && admitsNull { return nil }
    if let type, !Schema.matches(value, type: type) {
      // null is its own kind: "got null", not "got null null".
      let got = value == .null ? "null" : "\(value.kindName) \(value)"
      return "expected \(Schema.kindName(of: self)), got \(got)"
    }
    if let allowed = json["enum"]?.arrayValue, !allowed.contains(value) {
      let list = allowed.map(\.description).joined(separator: ", ")
      return "expected one of \(list), got \(value)"
    }
    if let pattern = json["pattern"]?.stringValue, let text = value.stringValue {
      // ICU's dialect (NSRegularExpression), as docs/wrapp/types.md § "Kinds" says.
      guard let regex = try? NSRegularExpression(pattern: pattern) else {
        return "the kind's pattern \(pattern) isn't a regular expression"
      }
      let range = NSRange(text.startIndex..., in: text)
      if regex.firstMatch(in: text, range: range) == nil {
        return "\(value) doesn't match \(pattern)"
      }
    }
    return boundsProblem(with: value) ?? itemsProblem(with: value, depth: depth)
      ?? fieldsProblem(with: value, depth: depth)
  }

  /// `minimum` and `maximum` for a number, `minItems` and `maxItems` for a list's length.
  private func boundsProblem(with value: JSONValue) -> String? {
    if let number = value.numberValue {
      if let least = json["minimum"]?.numberValue, number < least {
        return "expected at least \(JSONValue.number(least)), got \(value)"
      }
      if let most = json["maximum"]?.numberValue, number > most {
        return "expected at most \(JSONValue.number(most)), got \(value)"
      }
    }
    if let count = value.arrayValue?.count {
      if let least = json["minItems"]?.intValue, count < least {
        return "expected a list of at least \(least), got \(count): \(value)"
      }
      if let most = json["maxItems"]?.intValue, count > most {
        return "expected a list of at most \(most), got \(count): \(value)"
      }
    }
    return nil
  }

  private func itemsProblem(with value: JSONValue, depth: Int) -> String? {
    guard let items, let array = value.arrayValue else { return nil }
    for (index, item) in array.enumerated() {
      if let problem = items.checked(item, depth: depth + 1) {
        return "item \(index + 1): \(problem)"
      }
    }
    return nil
  }

  /// `properties`, `required` and `additionalProperties`: an object's fields.
  private func fieldsProblem(with value: JSONValue, depth: Int) -> String? {
    guard let object = value.objectValue else { return nil }
    let properties = json["properties"]?.objectValue ?? [:]
    for case .string(let name) in json["required"]?.arrayValue ?? [] where object[name] == nil {
      return "expected a field \(name), missing from \(value)"
    }
    for (name, field) in object.sorted(by: { $0.key < $1.key }) {
      if let schema = properties[name] {
        if let problem = part(schema).checked(field, depth: depth + 1) {
          return "field \(name): \(problem)"
        }
        continue
      }
      switch json["additionalProperties"] {
      case .bool(false)?:
        let known = properties.keys.sorted().joined(separator: ", ")
        return "expected only the fields \(known), got \(name) in \(value)"
      case let schema? where schema.objectValue != nil:
        if let problem = part(schema).checked(field, depth: depth + 1) {
          return "field \(name): \(problem)"
        }
      default: break
      }
    }
    return nil
  }

  /// Whether text can name a handle: names joined by `::`, each of letters, digits, `-`,
  /// `_` and `.` (docs/wrapp/syntax.md § "Names and `AS`").
  public static func isHandleName(_ text: String) -> Bool {
    text.split(separator: "::", omittingEmptySubsequences: false).allSatisfy { part in
      !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
    }
  }

  private static func matches(_ value: JSONValue, type: String) -> Bool {
    switch type {
    case "string": value.stringValue != nil
    case "number": value.numberValue != nil
    case "integer": value.intValue != nil
    case "boolean": value.boolValue != nil
    case "array": value.arrayValue != nil
    case "object": value.objectValue != nil
    case "null": value == .null
    default: false
    }
  }

  /// The kind's name as a `.wap` file writes it (`text`, `app-relative-path`, `list`).
  public static func kindName(of schema: Schema) -> String {
    if let branch = schema.nullableBranch { return kindName(of: branch) + " or null" }
    if schema.admitsNull, schema.type != nil {
      return kindName(of: Schema(json: schema.json.removing("type").adding("type", schema.type!)))
        + " or null"
    }
    if let name = referenced(schema.json["$ref"]) { return name }
    if let meaning = schema.meaning { return meaning.rawValue }
    if let handle = schema.handleKind { return handle.rawValue }
    switch schema.type {
    case "string": return "text"
    case "boolean": return "bool"
    case "array": return "list"
    case let type?: return type
    case nil: return "any"
    }
  }
}

extension JSONValue {
  /// An object without a field.
  fileprivate func removing(_ key: String) -> JSONValue {
    guard var object = objectValue else { return self }
    object[key] = nil
    return .object(object)
  }

  /// An object with a field set.
  fileprivate func adding(_ key: String, _ value: String) -> JSONValue {
    guard var object = objectValue else { return self }
    object[key] = .string(value)
    return .object(object)
  }
}
