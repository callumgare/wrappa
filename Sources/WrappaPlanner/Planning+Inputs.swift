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

// docs/wrappfile/input.md § "Its value" and § "What it allows".
extension Planning {
  /// A given input read by its kind, and checked: a value that doesn't parse as its kind
  /// fails the plan at its `INPUT`; a path must be there; a path or URL allows reaching
  /// what it names.
  mutating func readGiven(
    _ given: GivenInput, name: String, schema: Schema, at location: SourceLocation
  ) -> Evaluated {
    let declaration = "INPUT \(name), of kind \(Schema.kindName(of: schema))"
    func wrong(_ message: String) -> Evaluated {
      problems.append(
        Problem(check: "wrong-kind", message: "\(declaration): \(message)", location: location))
      return .unknown
    }
    let value: JSONValue
    switch (schema.meaning, given) {
    case (.hostRelativePath, .text(let text)), (.hostRelativePath, .value(.string(let text))),
      (.hostRelativePath, .hostRelativePath(let text)):
      return hostPath(text, at: location)
    case (.url, .text(let text)), (.url, .value(.string(let text))), (.url, .url(let text)):
      guard let scheme = URL(string: text)?.scheme?.lowercased(),
        ["http", "https"].contains(scheme)
      else { return wrong("given \(text), which isn't an http or https URL") }
      access.requests.append(text)
      return .value(.string(text))
    case (_, .hostRelativePath), (_, .url), (.hostRelativePath, _), (.url, _):
      return wrong("given \(given.described)")
    case (_, .text(let text)):
      value = Kinds.read(text, as: schema)
    case (_, .value(let given)):
      value = given
    }
    if let problem = schema.problem(with: value) { return wrong("given \(problem)") }
    return .value(value)
  }

  /// A `host-relative-path` input's path: a relative one from the current directory, as
  /// given on the command line. It must be there, and may then be read, with everything
  /// beneath it (docs/wrappfile/input.md § "What it allows").
  private mutating func hostPath(_ text: String, at location: SourceLocation) -> Evaluated {
    if text.contains("://") {
      if text.hasPrefix("http://") || text.hasPrefix("https://") { access.requests.append(text) }
      return .value(.string(text))
    }
    let path = HostPath.full(text, folder: URL(fileURLWithPath: request.currentDirectory))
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
  /// doesn't go unnoticed (docs/wrappfile/input.md § "Giving one").
  mutating func checkGivenInputs() {
    for name in request.inputs.keys.sorted() where file.inputs[name] == nil {
      let declared = file.inputs.keys.sorted()
      problems.append(
        Problem(
          check: "undeclared-input",
          message: "--input \(name) is given, but the Wrappfile declares no INPUT \(name)"
            + (declared.isEmpty ? "" : ": it declares \(declared.joined(separator: ", "))"),
          location: nil))
    }
  }

  /// What's worth knowing once the target is planned: an `INPUT`, `CONST` or `STATE`
  /// nothing reads, and an input given that the target never reads, which is only that.
  /// See:
  /// - docs/wrappfile/value-expressions.md § "Values"
  /// - docs/wrappfile/input.md § "Giving one"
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
