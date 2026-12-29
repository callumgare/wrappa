import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// What a handler's describe answers beside its steps, applied where it's used: the variables
// it sets and its warnings (docs/extensions/protocol/actions.md § "The actions").
extension Planning {
  /// A describe's `warnings`, each at the use's line as `handler-warning`; a core
  /// module's `{"check", "message"}` with its own check and message, as its refusal's are
  /// (docs/extensions/protocol/actions.md § "The actions" - warnings).
  mutating func handlerWarnings(
    _ answer: JSONValue, implementation: HandlerImplementation, useName: String,
    at location: SourceLocation
  ) {
    for warning in answer["warnings"]?.arrayValue ?? [] {
      if implementation.core != nil, let check = warning["check"]?.stringValue,
        let message = warning["message"]?.stringValue
      {
        warnings.append(Problem(check: check, message: message, location: location))
        continue
      }
      let text = warning.stringValue ?? warning["message"]?.stringValue ?? warning.jsonText
      warnings.append(
        Problem(check: "handler-warning", message: "\(useName): \(text)", location: location))
    }
  }

  /// `sets`: each variable's new value, as a `SET` after the use's steps, a module's handler
  /// naming its module's variables by their short names
  /// (docs/extensions/protocol/actions.md § "The actions").
  mutating func applySets(
    _ sets: JSONValue?, file: Int, useName: String, at location: SourceLocation
  ) {
    guard let sets = sets?.objectValue else { return }
    let isModule = program.files.indices.contains(file) && program.files[file].isModule
    for (name, value) in sets.sorted(by: { $0.key < $1.key }) {
      // docs/wrapp/variables-and-signals.md § "Variables" - a module's variables are its own,
      // which a SET elsewhere can't change, so a handler sets a variable by its name alone: a
      // module's handler its own module's, the `.wap` file's one declared where it's used
      // (docs/extensions/protocol/actions.md § "The actions" - sets).
      let id: DeclID? =
        name.contains("::")
        ? nil
        : isModule
          ? instances[file]?.names[NameKey.value([], "var", name)]?.id
          : scope.declaration([], "var", name)
      guard let id, let variable = scope.vars[id] else {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: name.contains("::")
              ? "\(useName) sets the variable \(name), a module's, which only that module's own "
                + "handlers set, naming it by its name alone"
              : "\(useName) sets the variable \(name), which isn't declared where it's used",
            location: location))
        continue
      }
      let old = variable.value
      scope.vars[id]?.value = checked(
        .value(value), variable.schema, "\(useName) sets \(name)", at: location)
      varSet(id, from: old)
    }
  }
}
