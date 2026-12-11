import WrappaExtensionKit
import WrappaSyntax

// What a custom instruction's use gives its `PARAM`s, resolved where it's used: a path in
// it in the folder of the file giving it, through a kind a `REGISTER KIND` declares too.
// - docs/wrappfile/blocks-and-scope.md § "Lexical scope"
// - docs/wrappfile/types.md § "Text with a meaning"
extension Planning {
  /// The kinds a definition's `PARAM`s name, for resolving what's given to them: one a
  /// `REGISTER KIND` declares found where the instruction is defined, as its `PARAM`s are.
  func paramKinds(of definition: Definition) -> [String: Schema] {
    var kinds: [String: Schema] = [:]
    let named = { (written: String) -> Schema? in
      if case .schema(let schema) = Kinds.named(written) { return schema }
      return self.declaredKind(written, names: definition.names)
    }
    for param in (definition.node.syntax.body ?? []).prefix(while: {
      $0.keyword.uppercased() == "PARAM"
    }) {
      let line = ParamLine(param)
      guard let name = line.name else { continue }
      let written = line.options["kind"].flatMap { $0 } ?? "text"
      guard var schema = named(written) else { continue }
      if let of = line.options["of"].flatMap({ $0 }), let item = named(of) {
        schema = schema.with(schema.type == "object" ? "additionalProperties" : "items", item.json)
      }
      kinds[name] = schema
    }
    return kinds
  }

  /// A value given where a declaration's kind takes it (a `CONST`'s, `STATE`'s or `SET`'s,
  /// a default, a module's param, a `TRIGGER`'s field): checked against its kind, then its
  /// paths written in full, in the folder of the file whose line gives it
  /// (docs/wrappfile/types.md § "Text with a meaning" - checked, and resolved, where it's
  /// given).
  mutating func given(
    _ value: Evaluated, _ schema: Schema?, _ declaration: String, at location: SourceLocation
  ) -> Evaluated {
    resolved(checked(value, schema, declaration, at: location), schema, at: location)
  }

  /// A value given for a kind with its paths written in full where it's given: a path of
  /// the Mac's in the folder of the file whose line gives it, one in the app normalized; in
  /// a list's items and an object's values too.
  mutating func resolved(_ value: Evaluated, _ schema: Schema?, at location: SourceLocation)
    -> Evaluated
  {
    guard let schema, case .value(let known) = value else { return value }
    return .value(fullPaths(known, schema: schema, at: location))
  }

  /// Through a kind a `REGISTER KIND` declares too, its fields', recursively
  /// (docs/wrappfile/types.md § "Text with a meaning" - checked and resolved where it's
  /// given).
  mutating func fullPaths(_ value: JSONValue, schema given: Schema, at location: SourceLocation)
    -> JSONValue
  {
    let schema = given.dereferenced
    switch value {
    case .array(let items):
      guard let item = schema.items else { return value }
      return .array(items.map { fullPaths($0, schema: item, at: location) })
    case .object(var fields):
      let properties = schema.json["properties"]?.objectValue ?? [:]
      let other = schema.json["additionalProperties"].flatMap {
        $0.objectValue == nil ? nil : schema.part($0)
      }
      for (name, field) in fields {
        guard let kind = properties[name].map(schema.part) ?? other else { continue }
        fields[name] = fullPaths(field, schema: kind, at: location)
      }
      return .object(fields)
    default:
      return fullForm(value, schema: schema, at: location)
    }
  }
}
