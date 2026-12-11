import Foundation

// A kind's `$defs` gathered at its root, and its fields' defaults filled in.
// See docs/wrappfile/types.md § "The JSON form".
extension Schema {
  /// The schema with each `$defs` below its root moved to its root, as a kind's schema
  /// put in a list's `items` or a field brings the kinds it names with it.
  public func hoistingDefs() -> Schema {
    var found: [String: JSONValue] = [:]
    let stripped = Self.strippingDefs(json, into: &found)
    guard !found.isEmpty, var object = stripped.objectValue else { return self }
    object["$defs"] = .object(found)
    return Schema(json: .object(object))
  }

  private static func strippingDefs(_ json: JSONValue, into found: inout [String: JSONValue])
    -> JSONValue
  {
    switch json {
    case .object(var object):
      if let defs = object.removeValue(forKey: "$defs")?.objectValue {
        for (name, def) in defs { found[name] = strippingDefs(def, into: &found) }
      }
      for key in ["items", "additionalProperties"] where object[key]?.objectValue != nil {
        object[key] = strippingDefs(object[key]!, into: &found)
      }
      if let properties = object["properties"]?.objectValue {
        object["properties"] = .object(properties.mapValues { strippingDefs($0, into: &found) })
      }
      // A kind or `null`, and a signature's arguments in order.
      for key in ["anyOf", "prefixItems"] {
        if let list = object[key]?.arrayValue {
          object[key] = .array(list.map { strippingDefs($0, into: &found) })
        }
      }
      return .object(object)
    default:
      return json
    }
  }

  /// A value with each field it leaves out that has a `default` filled in with it, in its
  /// lists' items and fields too, as a kind's field is its default when it isn't given
  /// (docs/wrappfile/types.md § "Kinds"). A value not of the kind is left as it is.
  public func filled(_ value: JSONValue) -> JSONValue {
    let schema = dereferenced
    switch value {
    case .array(let items):
      guard let item = schema.json["items"], item.objectValue != nil else { return value }
      let itemSchema = schema.part(item)
      return .array(items.map { itemSchema.filled($0) })
    case .object(var fields):
      let properties = schema.json["properties"]?.objectValue ?? [:]
      for (name, property) in properties {
        if let field = fields[name] {
          fields[name] = schema.part(property).filled(field)
        } else if let given = property["default"] {
          fields[name] = schema.part(property).filled(given)
        }
      }
      if let additional = schema.json["additionalProperties"], additional.objectValue != nil {
        let other = schema.part(additional)
        for (name, field) in fields where properties[name] == nil {
          fields[name] = other.filled(field)
        }
      }
      return .object(fields)
    default:
      return value
    }
  }

}
