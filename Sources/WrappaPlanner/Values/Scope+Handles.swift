import WrappaExtensionKit
import WrappaSyntax

// What's read of a handle a custom instruction's body names by a name of its own, by the
// name it has where it was given (docs/wrappfile/blocks-and-scope.md § "Lexical scope").

extension Scope {
  /// `${process.<name>…}`, known once it has started, so only where a value known when
  /// reached is taken: a watcher, an ON's TRIGGER, or anything in a launch. One a body was
  /// given is read by the name it was given by.
  /// - docs/wrappfile/states-and-signals.md § "Watching a process"
  /// - docs/execution-model.md § "When a value is known"
  func readProcess(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    guard reachedAllowed || inLaunch else {
      throw Problem(
        check: "known-when-reached",
        message: "\(lookup.base) is known only once the process has started, as the build "
          + "runs, so a build's step or SET can't read it: a watcher, or an ON's TRIGGER, can",
        location: location)
    }
    var read = lookup
    if let alias = handles[lookup.name], alias.kind == .process, let name = alias.name {
      read.name = name
    }
    return .reached(["read": .string(read.base)])
  }

  /// What a launch reads a state or store by (`state.mode`, `tools::store.cache`): one a
  /// body is given as a `PARAM` by the name it has where it was given, as the launch
  /// knows it.
  func launchRead(_ lookup: Lookup) -> String {
    let name = launchName(lookup)
    let parts = name.components(separatedBy: "::")
    return parts.dropLast().map { $0 + "::" }.joined() + lookup.namespace + "." + parts.last!
  }

  /// A state's or store's name as a launch knows it, without its namespace (`mode`,
  /// `tools::cache`).
  func launchName(_ lookup: Lookup) -> String {
    if lookup.modules.isEmpty, let alias = handles[lookup.name],
      alias.kind?.rawValue == lookup.namespace, let name = alias.name
    {
      return name
    }
    if let id = declaration(lookup.modules, lookup.namespace, lookup.name),
      let name = launchNames[id]
    {
      return name
    }
    return readPrefix + lookup.modules.map { $0 + "::" }.joined() + lookup.name
  }
}
