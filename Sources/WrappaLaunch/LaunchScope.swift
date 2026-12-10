import Foundation
import WrappaExtensionKit
import WrappaValues

/// What a launch's values read, known when reached: its states, starting from their values
/// at the build's end; the `CONST`s and `FOR` names it declares; the failure a `TRY`'s
/// `ELSE` reads; the Mac it's opened on; and its stores' folders
/// (docs/execution-model.md § "When a value is known";
/// docs/wrappfile/value-expressions.md).
struct LaunchScope: Sendable {
  /// Each state by its name with the module names it's read through (`mode`,
  /// `engine::mode`), as `launch.states` records them.
  var states: [String: JSONValue]
  /// Each `CONST` and `FOR` name the launch has declared, named as states are.
  var consts: [String: JSONValue] = [:]
  /// The failures the `ELSE`s being run read, innermost last.
  var failures: [LaunchFailure] = []
  /// The launch's stores, for `${store.…}`.
  var stores: LaunchStores?

  /// A read's namespace, and the name it's kept under: `state.mode` is `state` and
  /// `mode`, `engine::state.mode` is `state` and `engine::mode`.
  static func split(read: String) -> (namespace: String, key: String)? {
    let modules = read.range(of: "::", options: .backwards).map { read[..<$0.upperBound] } ?? ""
    let rest = read.dropFirst(modules.count)
    guard let dot = rest.firstIndex(of: ".") else { return nil }
    return (String(rest[..<dot]), String(modules + rest[rest.index(after: dot)...]))
  }

  /// A read's value here; nil for one that has none, which fails what reads it.
  func resolve(_ read: String) -> JSONValue? {
    if let platform = LaunchSession.read(read) { return platform }
    guard let (namespace, key) = Self.split(read: read) else { return nil }
    switch namespace {
    case "state": return states[key]
    case "const": return consts[key]
    case "error": return failures.last.flatMap { Self.field(key, of: $0) }
    case "store":
      // docs/wrappfile/stores.md § "At launch" - the store's folder, its `contents/`, an
      // absolute path on the Mac the app is opened on.
      guard let folder = stores?.contents(read: read) else { return nil }
      var path = folder.path(percentEncoded: false)
      while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
      return .string(path)
    default: return nil
    }
  }

  /// `${error.<field>}`: docs/wrappfile/value-expressions.md § "The failure a `TRY` reads".
  static func field(_ name: String, of failure: LaunchFailure) -> JSONValue? {
    switch name {
    case "step": failure.step.map { .string($0.step) } ?? .null
    case "exit-code": failure.exitCode.map { .number(Double($0)) } ?? .null
    case "message": .string(failure.message)
    default: nil
    }
  }

  /// A tagged value worked out here: `{"value": …}` known when planned, or
  /// `{"expression": …}` (docs/building/planning.md § "Its schema" - a value).
  func evaluate(_ tagged: JSONValue, at location: PlanLocation) throws(ValueProblem) -> JSONValue {
    try TaggedValues.evaluate(tagged["expression"] ?? tagged, at: location) { resolve($0) }
  }
}
