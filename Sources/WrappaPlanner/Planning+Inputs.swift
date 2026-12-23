import Foundation
import WrappaExtensionKit
import WrappaSyntax

/// An input's value as whoever runs the build gave it: text, read by the input's kind as
/// `--input` reads it; a JSON value; an absolute path; or a URL.
/// See docs/swift-api.md § "Describing a build".
package enum GivenInput: Sendable, Hashable {
  case text(String)
  case value(JSONValue)
  case hostRelativePath(String)
  case url(String)

  var described: String {
    switch self {
    case .text: "text"
    case .value(let value): value.kindName
    case .hostRelativePath: "a path"
    case .url: "a URL"
    }
  }
}

// docs/wrapp/instructions/input.md § "Its value" and § "What it allows".
extension Planning {
  /// A given input read by its kind, and checked: a value that doesn't parse as its kind
  /// fails the plan at its `INPUT`; each path in it must be there; each path or URL in it,
  /// at any depth (`--kind=list --of=host-relative-path`), allows reaching what it names.
  /// `keyword` is the declaration's, as its problems name it: `INPUT`, or a module's
  /// `PARAM` given to `wrappa module`.
  mutating func readGiven(
    _ given: GivenInput, name: String, schema: Schema, at location: SourceLocation,
    keyword: String = "INPUT"
  ) -> Evaluated {
    let declaration = "\(keyword) \(name), of kind \(Schema.kindName(of: schema))"
    func wrong(_ message: String) -> Evaluated {
      problems.append(
        Problem(check: "wrong-kind", message: "\(declaration): \(message)", location: location))
      return .unknown
    }
    let value: JSONValue
    switch (schema.meaning, given) {
    case (.hostRelativePath, .text(let text)), (.hostRelativePath, .value(.string(let text))),
      (.hostRelativePath, .hostRelativePath(let text)), (.url, .text(let text)),
      (.url, .value(.string(let text))), (.url, .url(let text)):
      value = .string(text)
    case (_, .hostRelativePath), (_, .url), (.hostRelativePath, _), (.url, _):
      return wrong("given \(given.described)")
    case (_, .text(let text)):
      // A value read as JSON nests at most as deep as an expression may.
      if !schema.takesText, JSONText.depth(of: text) > ExpressionParser.deepest {
        problems.append(
          Problem(
            check: "too-deep",
            message: "\(declaration): the value given nests more than "
              + "\(ExpressionParser.deepest) deep: wrappa reads no deeper", location: location))
        return .unknown
      }
      value = Kinds.read(text, as: schema)
    case (_, .value(let given)):
      guard given.depth <= ExpressionParser.deepest else {
        problems.append(
          Problem(
            check: "too-deep",
            message: "\(declaration): the value given nests more than "
              + "\(ExpressionParser.deepest) deep: wrappa reads no deeper", location: location))
        return .unknown
      }
      value = given
    }
    if let large = value.firstTooLarge {
      problems.append(
        Problem(
          check: "number-too-large",
          message: "\(declaration): \(JSONValue.number(large)) is ±2^53 or beyond "
            + "(9007199254740992), so it can't be kept exactly", location: location))
      return .unknown
    }
    if let problem = schema.problem(with: value) { return wrong(problem) }
    var failed = false
    let resolved = resolvePaths(
      in: schema.filled(value), schema, declaration: declaration, at: location, failed: &failed)
    return failed ? .unknown : .value(resolved)
  }

  /// Each path and URL a value holds, found by its kind, through a kind a `REGISTER KIND`
  /// declares too (docs/wrapp/instructions/register.md § "REGISTER KIND"): a `host-relative-path`
  /// resolved, checked to be there and allowed; a `url` checked and allowed.
  private mutating func resolvePaths(
    in value: JSONValue, _ given: Schema, declaration: String, at location: SourceLocation,
    failed: inout Bool
  ) -> JSONValue {
    let schema = given.dereferenced
    func wrong(_ message: String) {
      problems.append(
        Problem(check: "wrong-kind", message: "\(declaration): \(message)", location: location))
      failed = true
    }
    switch (value, schema.meaning) {
    case (.string(let text), .hostRelativePath):
      // docs/wrapp/instructions/input.md § "Its value" - a file or folder of the Mac's: never a URL.
      if text.contains("://") {
        wrong("given \(text), a URL, where a path of the Mac's is needed")
        return value
      }
      guard case .value(let path) = hostPath(text, at: location) else {
        failed = true
        return value
      }
      return path
    case (.string(let text), .url):
      guard let scheme = URL(string: text)?.scheme?.lowercased(),
        ["http", "https"].contains(scheme)
      else {
        wrong("given \(text), which isn't an http or https URL")
        return value
      }
      access.requests.append(text)
      return value
    case (.array(let items), _):
      guard let itemSchema = schema.items else { return value }
      return .array(
        items.map {
          resolvePaths(in: $0, itemSchema, declaration: declaration, at: location, failed: &failed)
        })
    case (.object(let fields), _):
      let properties = schema.json["properties"]?.objectValue ?? [:]
      let additional = schema.json["additionalProperties"].flatMap {
        $0.objectValue != nil ? schema.part($0) : nil
      }
      var resolved: [String: JSONValue] = [:]
      for (name, field) in fields {
        let fieldSchema = properties[name].map(schema.part) ?? additional
        resolved[name] =
          fieldSchema.map {
            resolvePaths(in: field, $0, declaration: declaration, at: location, failed: &failed)
          } ?? field
      }
      return .object(resolved)
    default:
      return value
    }
  }

  /// A `host-relative-path` input's path: a relative one from the current directory, as
  /// given on the command line. It must be there, and may then be read, with everything
  /// beneath it (docs/wrapp/instructions/input.md § "What it allows").
  private mutating func hostPath(_ text: String, at location: SourceLocation) -> Evaluated {
    // docs/wrapp/paths.md § "Paths given to wrappa" - every link followed.
    let path = Access.realPathText(
      URL(
        fileURLWithPath: HostPath.full(text, folder: URL(fileURLWithPath: request.currentDirectory))
      ))
    guard FileManager.default.fileExists(atPath: path) else {
      problems.append(
        Problem(
          check: "file-missing", message: "\(path), given as an input, isn't there",
          location: location))
      return .unknown
    }
    access.paths.append(path)
    return .value(.string(path))
  }

  /// An input given that the file declares nowhere is an error, so a misspelt name
  /// doesn't go unnoticed (docs/wrapp/instructions/input.md § "Giving one").
  mutating func checkGivenInputs() {
    for name in request.inputs.keys.sorted() where file.inputs[name] == nil {
      let declared = file.inputs.keys.sorted()
      problems.append(
        Problem(
          check: "undeclared-input",
          message: "--input \(name) is given, but the .wap file declares no INPUT \(name)"
            + (declared.isEmpty ? "" : ": it declares \(declared.joined(separator: ", "))"),
          location: nil))
    }
  }

  /// What's worth knowing once the target is planned: an `INPUT`, `CONST` or `STATE`
  /// nothing reads, and an input given that the target never reads, which is only that.
  /// See:
  /// - docs/wrapp/value-expressions.md § "Value expressions"
  /// - docs/wrapp/instructions/input.md § "Giving one"
  mutating func readWarnings() {
    for declaration in file.declarations {
      let given = declaration.namespace == "input" && request.inputs[declaration.name] != nil
      guard !given, !file.reads.contains("\(declaration.namespace).\(declaration.name)") else {
        continue
      }
      warnings.append(
        Problem(
          check: "unused-declaration",
          message: "nothing reads \(declaration.namespace).\(declaration.name)",
          location: declaration.location))
    }
    for name in request.inputs.keys.sorted() where !scope.inputsReached.contains(name) {
      guard let location = file.inputs[name] else { continue }
      warnings.append(
        Problem(
          check: "unread-input",
          message: "--input \(name) is given, but the target never reads input.\(name)",
          location: location))
    }
  }
}

/// JSON text, scanned without reading it.
enum JSONText {
  /// How deep the lists and objects in JSON text nest, at most, outside its strings.
  static func depth(of text: String) -> Int {
    var depth = 0
    var deepest = 0
    var inString = false
    var escaped = false
    for character in text.unicodeScalars {
      if inString {
        if escaped {
          escaped = false
        } else if character == "\\" {
          escaped = true
        } else if character == "\"" {
          inString = false
        }
        continue
      }
      switch character {
      case "\"": inString = true
      case "[", "{":
        depth += 1
        deepest = max(deepest, depth)
      case "]", "}": depth -= 1
      default: break
      }
    }
    return deepest
  }
}

extension JSONValue {
  /// How deep its lists and objects nest: 0 for a value that's neither. Walked with a
  /// stack, as a value given through the Swift API may nest deep.
  var depth: Int {
    var deepest = 0
    var pending: [(JSONValue, Int)] = [(self, 0)]
    while let (value, level) = pending.popLast() {
      switch value {
      case .array(let items):
        deepest = max(deepest, level + 1)
        pending += items.map { ($0, level + 1) }
      case .object(let fields):
        deepest = max(deepest, level + 1)
        pending += fields.values.map { ($0, level + 1) }
      default: break
      }
    }
    return deepest
  }

  /// The first number in it of ±2^53 or beyond, which a double can't keep exactly
  /// (docs/wrapp/types.md § "Values").
  var firstTooLarge: Double? {
    var pending: [JSONValue] = [self]
    while let value = pending.popLast() {
      switch value {
      case .number(let number) where abs(number) >= JSONValue.firstInexact: return number
      case .array(let items): pending += items
      case .object(let fields): pending += fields.values
      default: break
      }
    }
    return nil
  }
}
