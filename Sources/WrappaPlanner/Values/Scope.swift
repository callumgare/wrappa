import WrappaExtensionKit
import WrappaSyntax

/// The values declared so far along the run order, and what's read of them
/// (docs/wrappfile/blocks-and-scope.md § "Inherited scope": a declaration is used below
/// it). Until stages are planned (M2c), it's the top level's.
final class Scope: ValueEnvironment {
  /// An `INPUT` declared: its kind, and its value, given or its default.
  struct InputSlot {
    var schema: Schema?
    /// Its value; nil when nothing gives it one, which is an error only when it's read.
    var value: Evaluated?
    var missingReported = false
  }

  /// A `STATE` declared: its kind, and its value as it stands; nil before anything sets it.
  struct StateSlot {
    var schema: Schema?
    var value: Evaluated?
  }

  let mac: Mac
  /// Whether it's `lint` planning, which reads an input it isn't given as unknown rather
  /// than failing (docs/cli.md § "What it checks" - checked but not planned).
  let lint: Bool
  var inputs: [String: InputSlot] = [:]
  var consts: [String: Evaluated] = [:]
  var states: [String: StateSlot] = [:]
  /// The inputs read, each with the value it was read as
  /// (docs/building/planning.md § "Its schema" - `inputs`).
  var inputsRead: [String: JSONValue] = [:]
  /// The names of the inputs read, known or not.
  var inputsReached: Set<String> = []
  /// Whether a launch's values are being read, where a state and `${platform.…}` are
  /// known only when the app is opened (docs/execution-model.md § "When a value is known").
  var inLaunch = false
  /// Whether an input `lint` wasn't given was read, so the target isn't planned.
  var readsUngiven = false
  /// Where each name is declared at the top level of the file (`const.title`), for
  /// saying a name read above its declaration is declared below.
  var declaredInFile: [String: SourceLocation] = [:]

  init(mac: Mac, lint: Bool) {
    self.mac = mac
    self.lint = lint
  }

  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    guard lookup.modules.isEmpty else {
      throw Problem(
        check: "not-yet-supported",
        message: "\(lookup.base): a module's values are read with modules, from M2c",
        location: location)
    }
    switch lookup.namespace {
    case "input": return try readInput(lookup, at: location)
    case "const":
      guard let value = consts[lookup.name] else { throw undeclared(lookup, at: location) }
      return value
    case "state":
      guard let state = states[lookup.name] else { throw undeclared(lookup, at: location) }
      if inLaunch { return .reached(["read": .string(lookup.base)]) }
      // docs/wrappfile/instructions.md § "STATE" - reading it before a SET is an error.
      guard let value = state.value else {
        throw Problem(
          check: "state-not-set",
          message: "\(lookup.base) has no value here: nothing has set it yet", location: location)
      }
      return value
    case "platform":
      // docs/wrappfile/value-expressions.md § "Values" - in a build, the Mac building; at
      // launch, the Mac the app is opened on.
      if inLaunch && ["arch", "macos"].contains(lookup.name) {
        return .reached(["read": .string(lookup.base)])
      }
      switch lookup.name {
      case "arch": return .value(.string(mac.arch))
      case "macos": return .value(.string(mac.macos))
      default:
        throw Problem(
          check: "undeclared-name",
          message: "\(lookup.base) isn't a platform value: there are platform.arch and "
            + "platform.macos", location: location)
      }
    case "signal", "process", "store":
      throw Problem(
        check: "not-yet-supported",
        message: "\(lookup.base): \(lookup.namespace)s are read from M3", location: location)
    default:
      throw undeclared(lookup, at: location)
    }
  }

  /// An input's value; one nothing gives a value fails the plan at the first line that
  /// reads it (docs/wrappfile/input.md § "Giving one").
  private func readInput(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    guard var slot = inputs[lookup.name] else { throw undeclared(lookup, at: location) }
    inputsReached.insert(lookup.name)
    guard let value = slot.value else {
      if lint {
        readsUngiven = true
        return .unknown
      }
      guard !slot.missingReported else { return .unknown }
      slot.missingReported = true
      inputs[lookup.name] = slot
      throw Problem(
        check: "missing-input",
        message: "\(lookup.base) is read here, but nothing gives it a value: give it with "
          + "--input \(lookup.name)=<value>, or give its INPUT a --default", location: location)
    }
    if case .value(let known) = value { inputsRead[lookup.name] = known }
    return value
  }

  /// A name read that isn't declared above it: one declared below says so.
  func undeclared(_ lookup: Lookup, at location: SourceLocation) -> Problem {
    let known = ["input", "const", "state", "param", "handler", "error"]
    guard known.contains(lookup.namespace) else {
      return Problem(
        check: "undeclared-name",
        message: "\(lookup.base): \(lookup.namespace) isn't a namespace values are read "
          + "through", location: location)
    }
    if let below = declaredInFile[lookup.base], below.line > location.line {
      return Problem(
        check: "undeclared-name",
        message: "\(lookup.base) is read here, but declared below, on line \(below.line): a "
          + "value is read only below its declaration", location: location)
    }
    return Problem(
      check: "undeclared-name", message: "\(lookup.base) isn't declared", location: location)
  }
}
