import WrappaExtensionKit
import WrappaSyntax

// `REGISTER KIND`, a kind of a Wrappfile's own, and `--kind` naming one:
// - docs/wrappfile/types.md § "REGISTER KIND"
// - docs/wrappfile/instructions.md § "REGISTER KIND"
// - docs/wrappfile/types.md § "The JSON form" - a slot of one is a `$ref` into `$defs`
extension Planning {
  /// `REGISTER KIND <name>`: a record of its `FIELD`s, each of a value's kind, those with
  /// no default required, and no field it doesn't name; declared with inherited scope
  /// once its block ends, so no field names its own kind.
  mutating func planKind(_ node: BoundNode) {
    let syntax = node.syntax
    guard let word = syntax.firstPlainWord, let name = word.literal else { return }
    // A kind is named as an instruction is, and never as one of wrappa's own kinds, which
    // `--kind=<name>` names first (clarified 2026-12-11).
    if Kinds.names.contains(name.lowercased()) || !NameRule.instruction.allows(name) {
      problems.append(
        Problem(
          check: "bad-name",
          message: Kinds.names.contains(name.lowercased())
            ? "a kind can't be named \(name), one of wrappa's own kinds"
            : "`\(name)` isn't a kind's name: a name is \(NameRule.instruction.description)",
          location: word.location))
      return
    }
    if isDeclared("kind", name) {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "the kind \(name) is declared already: a REGISTER KIND is declared once",
          location: syntax.location))
      return
    }
    var properties: [String: JSONValue] = [:]
    var required: [JSONValue] = []
    var defs: [String: JSONValue] = [:]
    for field in node.body ?? [] where field.syntax.keyword.uppercased() == "FIELD" {
      guard let fieldName = Self.name(of: field.syntax) else { continue }
      let (schema, defaultValue) = kind(of: field.syntax, "FIELD", value: nil)
      guard var json = schema?.json.objectValue else { continue }
      if let nested = json.removeValue(forKey: "$defs")?.objectValue {
        defs.merge(nested) { first, _ in first }
      }
      switch defaultValue {
      case .value(let value)?: json["default"] = value
      case nil: required.append(.string(fieldName))
      default: break
      }
      properties[fieldName] = .object(json)
    }
    var record: [String: JSONValue] = [
      "type": "object", "properties": .object(properties), "required": .array(required),
      "additionalProperties": false,
    ]
    if !defs.isEmpty { record["$defs"] = .object(defs) }
    let id = declID(syntax.location)
    scope.kinds[id] = Schema(json: .object(record))
    scope.names[NameKey.value([], "kind", name)] = NameEntry(id: id)
  }

  /// The kind `--kind=<name>` names when a `REGISTER KIND` declares it, seen here: its own
  /// by its name, a module's through the module's name (`wine::session`); as a `$ref` to
  /// it under its full name, with the `$defs` it needs. Nil when nothing declares it.
  func declaredKind(_ written: String, names: NameTable? = nil) -> Schema? {
    let parts = written.components(separatedBy: "::")
    let modules = Array(parts.dropLast())
    guard let id = (names ?? scope.names)[NameKey.value(modules, "kind", parts.last!)]?.id,
      let record = scope.kinds[id]
    else { return nil }
    // A kind's own `$defs` are named where it's declared; here, under the same prefix.
    let prefix = modules.map { $0.lowercased() + "::" }.joined()
    let full = prefix + parts.last!
    var defs = record.defs.mapValues { Self.prefixingRefs($0, prefix) }
    defs = Dictionary(uniqueKeysWithValues: defs.map { (prefix + $0.key, $0.value) })
    var own = record.json.objectValue ?? [:]
    own["$defs"] = nil
    defs[full] = Self.prefixingRefs(.object(own), prefix)
    return Schema(json: ["$ref": .string("#/$defs/" + full), "$defs": .object(defs)])
  }

  /// A schema whose `$ref`s name kinds by another prefix.
  static func prefixingRefs(_ json: JSONValue, _ prefix: String) -> JSONValue {
    guard !prefix.isEmpty else { return json }
    switch json {
    case .object(let object):
      var result: [String: JSONValue] = [:]
      for (key, value) in object {
        if key == "$ref", let text = value.stringValue, text.hasPrefix("#/$defs/") {
          result[key] = .string("#/$defs/" + prefix + text.dropFirst("#/$defs/".count))
        } else if key == "enum" || key == "default" {
          result[key] = value
        } else {
          result[key] = prefixingRefs(value, prefix)
        }
      }
      return .object(result)
    case .array(let items):
      return .array(items.map { prefixingRefs($0, prefix) })
    default:
      return json
    }
  }
}
