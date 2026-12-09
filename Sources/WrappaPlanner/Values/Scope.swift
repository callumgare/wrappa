import WrappaExtensionKit
import WrappaSyntax

/// The values declared so far along the run order, and what's read of them
/// (docs/wrappfile/blocks-and-scope.md § "Inherited scope": a declaration is used below
/// it). Each value is kept by its declaration, and found through the names the stage being
/// planned has, so a state is one value along the run order whichever stage names it.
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
  var inputs: [DeclID: InputSlot] = [:]
  var consts: [DeclID: Evaluated] = [:]
  var states: [DeclID: StateSlot] = [:]
  /// The names the stage, or top level, being planned has where it's being planned.
  var names: NameTable = [:]
  /// The params of the file being planned: a module's, given on its `USE`
  /// (docs/modules/overview.md § "Its params").
  var params: [String: Evaluated] = [:]
  /// The file whose lines are being planned.
  var file = 0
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
  /// For each file, the line each value is first declared on, for saying a name read
  /// above its declaration is declared below.
  var declaredLines: [Int: [String: Int]] = [:]

  init(mac: Mac, lint: Bool) {
    self.mac = mac
    self.lint = lint
  }

  /// The declaration a value's name stands for here.
  func declaration(_ modules: [String], _ namespace: String, _ name: String) -> DeclID? {
    names[NameKey.value(modules, namespace, name)]?.id
  }

  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    // Through a module that couldn't be read, which was reported.
    if let first = lookup.modules.first, names[NameKey.unread(first)] != nil { return .unknown }
    switch lookup.namespace {
    case "input": return try readInput(lookup, at: location)
    case "const":
      guard let id = declaration(lookup.modules, "const", lookup.name), let value = consts[id]
      else { throw undeclared(lookup, at: location) }
      return value
    case "state":
      guard let id = declaration(lookup.modules, "state", lookup.name), let state = states[id]
      else { throw undeclared(lookup, at: location) }
      if inLaunch { return .reached(["read": .string(lookup.base)]) }
      // docs/wrappfile/instructions.md § "STATE" - reading it before a SET is an error.
      guard let value = state.value else {
        throw Problem(
          check: "state-not-set",
          message: "\(lookup.base) has no value here: nothing has set it yet", location: location)
      }
      return value
    case "param" where lookup.modules.isEmpty:
      guard let value = params[lookup.name] else { throw undeclared(lookup, at: location) }
      return value
    case _ where !lookup.modules.isEmpty:
      throw Problem(
        check: "not-yet-supported",
        message: "\(lookup.base): a module's \(lookup.namespace)s are read from M3",
        location: location)
    case "platform":
      return try readPlatform(lookup, at: location)
    case "signal", "process", "store":
      throw Problem(
        check: "not-yet-supported",
        message: "\(lookup.base): \(lookup.namespace)s are read from M3", location: location)
    default:
      throw undeclared(lookup, at: location)
    }
  }

  /// docs/wrappfile/value-expressions.md § "Values" - in a build, the Mac building; at
  /// launch, the Mac the app is opened on.
  private func readPlatform(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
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
  }

  /// An input's value; one nothing gives a value fails the plan at the first line that
  /// reads it (docs/wrappfile/input.md § "Giving one").
  private func readInput(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    guard let id = declaration(lookup.modules, "input", lookup.name), var slot = inputs[id] else {
      throw undeclared(lookup, at: location)
    }
    inputsReached.insert(lookup.name)
    guard let value = slot.value else {
      if lint {
        readsUngiven = true
        return .unknown
      }
      guard !slot.missingReported else { return .unknown }
      slot.missingReported = true
      inputs[id] = slot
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
    let key = NameKey.value(lookup.modules, lookup.namespace, lookup.name)
    if let line = declaredLines[file]?[key], line > location.line {
      return Problem(
        check: "undeclared-name",
        message: "\(lookup.base) is read here, but declared below, on line \(line): a "
          + "value is read only below its declaration", location: location)
    }
    return Problem(
      check: "undeclared-name", message: "\(lookup.base) isn't declared here", location: location)
  }
}
