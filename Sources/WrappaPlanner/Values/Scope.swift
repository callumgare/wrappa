import WrappaExtensionKit
import WrappaSyntax

/// The event an `ON` hears, as its body reads it
/// (docs/wrapp/variables-and-signals.md § "A trigger's data").
struct HeardEvent {
  /// What it is, for a message: `the signal copying`, `VAR CHANGE`, `LOG`.
  var what: String
  /// Its data's fields.
  var fields: [String] = []
  /// Those of them that are text a regex found, with no kind of their own: each is read by
  /// the slot it's given to, as a written word is.
  var found: Set<String> = []
  /// Its data, for a trigger known when planned; nil for one known only when reached.
  var data: JSONValue?
}

/// The values declared so far along the run order, and what's read of them
/// (docs/wrapp/blocks-and-scope.md § "Inherited scope": a declaration is used below
/// it). Each value is kept by its declaration, and found through the names the stage being
/// planned has, so a variable is one value along the run order whichever stage names it.
final class Scope: ValueEnvironment {
  /// An `INPUT` declared: its kind, and its value, given or its default.
  struct InputSlot {
    var schema: Schema?
    /// Its value; nil when nothing gives it one, which is an error only when it's read.
    var value: Evaluated?
    var missingReported = false
  }

  /// A `VAR` declared: its kind, and its value as it stands; nil before anything sets it.
  struct VarSlot {
    var schema: Schema?
    var value: Evaluated?
  }

  let mac: Mac
  /// Whether it's `lint` planning, which reads an input it isn't given as unknown rather
  /// than failing (docs/cli/lint.md § "What it checks" - checked but not planned).
  let lint: Bool
  var inputs: [DeclID: InputSlot] = [:]
  /// Each `CONST`'s value, and each `FOR`'s item in the pass being planned.
  var consts: [DeclID: Evaluated] = [:]
  var vars: [DeclID: VarSlot] = [:]
  /// Each `REGISTER KIND`'s record, by its declaration: its schema, the kinds its fields
  /// name under its `$defs`, by their names where it's declared
  /// (docs/wrapp/instructions/register.md § "REGISTER KIND").
  var kinds: [DeclID: Schema] = [:]
  /// The names the stage, or top level, being planned has where it's being planned.
  var names: NameTable = [:]
  /// The params of the file being planned: a module's, given on its `USE`
  /// (docs/modules/overview.md § "Its params").
  var params: [String: Evaluated] = [:]
  /// The file whose lines are being planned.
  var file = 0
  /// The inputs read, each with the value it was read as
  /// (docs/formats/plan.md § "Its schema" - `inputs`).
  var inputsRead: [String: JSONValue] = [:]
  /// The names of the inputs read, known or not.
  var inputsReached: Set<String> = []
  /// Whether a launch's values are being read, where a variable and `${platform.…}` are
  /// known only when the app is opened (docs/execution-model.md § "When a value is known").
  var inLaunch = false
  /// Whether a one-program launch is being read, and when: its program and arguments take
  /// only values known when planned and `${platform.…}`, never a store
  /// (docs/wrapp/instructions/launch.md § "LAUNCH").
  var oneProgramLaunch: OneProgramLaunch?

  /// When a one-program launch is read.
  enum OneProgramLaunch {
    /// Checked where it's written, as every one reached is: a variable is unknown there, as
    /// the launch reads its value at the build's end.
    case atItsLine
    /// The one that won, planned at the build's end: a variable is read at its value there,
    /// known when planned (docs/wrapp/variables-and-signals.md § "Known when planning").
    case atBuildEnd
  }
  /// Whether an input `lint` wasn't given was read, so the target isn't planned.
  var readsUngiven = false
  /// For each file, the line each value is first declared on, for saying a name read
  /// above its declaration is declared below.
  var declaredLines: [Int: [String: Int]] = [:]
  /// The declarations made only in an `IF` branch the build didn't take: they have no value,
  /// so reading one is an error (docs/wrapp/blocks-and-scope.md § "In an `IF`").
  var notTaken: Set<DeclID> = []
  /// How many `TRY` `ELSE`s of a launch the values being read are in, where `${error.…}` is
  /// read (docs/wrapp/instructions/try.md § "TRY").
  var tryElses = 0
  /// What a variable read in a launch is written in front of: the module names the bodies
  /// being expanded are reached through (docs/formats/plan.md § "Its schema").
  var readPrefix = ""
  /// The handles the body being expanded names by names of its own, by those names
  /// (docs/wrapp/blocks-and-scope.md § "Lexical scope").
  var handles: [String: HandleAlias] = [:]
  /// The name the plan and a launch know a variable, store or signal by, by its declaration,
  /// for one a use returned, which the caller names otherwise (`PASS phase AS other` is
  /// `phase`; `MODE AS mode`'s body's variable is `mode`)
  /// (docs/wrapp/instructions/return.md § "RETURN").
  var launchNames: [DeclID: String] = [:]
  /// The stores a launch reads with `${store.…}`, each by its declaration and the name it's
  /// read by, for the plan's `stores`.
  var storesRead: [(DeclID, String)] = []
  /// The event the `ON` whose body is being planned hears; nil outside one
  /// (docs/wrapp/variables-and-signals.md § "A trigger's data").
  var event: HeardEvent?
  /// Whether values known only when reached may be read: a watcher's, and a build's `ON`
  /// body's (docs/execution-model.md § "When a value is known").
  var reachedAllowed = false
  /// While a build's `ON` body heard as the build runs is planned: the variables it reads,
  /// each read when it's reached, by the name it's read as; nil otherwise.
  var varReads: [String: DeclID]?
  /// What a registered handler's block is given, `${handler.…}`, while its steps are
  /// planned where it's used; nil elsewhere (docs/extensions/extension-points.md
  /// § "REGISTER" - what the handler is given has lexical scope).
  /// A runner's in a launch may be known only when reached, its command reading a
  /// variable (docs/extensions/extension-points.md § "Its forms").
  var handler: [String: Evaluated]?
  /// The names only the built `.wap` file's top-level `FROM` gave it, while a top-level
  /// statement that takes effect with a target is planned: it may not use one, as `FROM` is
  /// skipped with a target (docs/wrapp/instructions/from.md § "FROM"). Empty elsewhere.
  var fromOnly: [String: DeclID] = [:]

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
    case "const", "loop":
      let id = try declared(lookup, at: location)
      guard let value = consts[id] else { throw undeclared(lookup, at: location) }
      return value
    case "var":
      return try readVar(lookup, at: location)
    case "param" where lookup.modules.isEmpty && handles[lookup.name]?.isParam == true:
      return try readHandleParam(lookup, at: location)
    case "param" where lookup.modules.isEmpty, "handler" where lookup.modules.isEmpty:
      // A block's own values: its params, or `${handler.…}` in a REGISTER's block.
      let value =
        lookup.namespace == "param"
        ? params[lookup.name] : handler?[lookup.name]
      guard let value else { throw undeclared(lookup, at: location) }
      return value
    case "store":
      return try readStore(lookup, at: location)
    case _ where !lookup.modules.isEmpty:
      // docs/modules/overview.md § "Its namespace" - a module's declared values are
      // read through its name; a param, a handler's value, a failure and the Mac are no
      // module's, so through one they're undeclared.
      throw Problem(
        check: "undeclared-name",
        message: "\(lookup.base): a module's \(lookup.namespace)s aren't read through its name",
        location: location)
    case "platform":
      return try readPlatform(lookup, at: location)
    case "error":
      return try readFailure(lookup, at: location)
    case "event":
      return try readEvent(lookup, at: location)
    case "process": return try readProcess(lookup, at: location)
    default:
      throw undeclared(lookup, at: location)
    }
  }

  /// `${param.<name>…}` for a `PARAM` of a handle's kind: what the handle it was given
  /// has to read, a process's fields or a variable's or store's value, as read through its
  /// own namespace; a signal, lock, stage or mount has none
  /// (docs/wrapp/instructions/param.md § "PARAM").
  private func readHandleParam(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    let alias = handles[lookup.name]!
    let kind = alias.kind ?? .process
    guard [.process, .var, .store].contains(kind) else {
      throw Problem(
        check: "wrong-kind",
        message: "\(lookup.base) is a \(kind.word), a handle with no value to read: it's "
          + "named bare where a \(kind.word) is", location: location)
    }
    var read = lookup
    read.namespace = kind.rawValue
    return try self.read(read, at: location)
  }

  /// docs/wrapp/instructions/var.md § "VAR" - reading it before a SET is an error; in a
  /// launch it's known when reached.
  private func readVar(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    let id = try declared(lookup, at: location)
    guard let variable = vars[id] else { throw undeclared(lookup, at: location) }
    switch oneProgramLaunch {
    case .atItsLine?: return .unknown
    case .atBuildEnd?: break
    case nil:
      if inLaunch { return .reached(["read": .string(launchRead(lookup))]) }
    }
    if varReads != nil {
      varReads?[lookup.base] = id
      return .reached(["read": .string(lookup.base)])
    }
    guard let value = variable.value else {
      throw Problem(
        check: "var-not-set",
        message: "\(lookup.base) has no value here: nothing has set it yet", location: location)
    }
    return value
  }

  /// `${event.<field>}`: the data of the trigger being handled, only in an `ON`, and only a
  /// field that `ON`'s event has (docs/wrapp/variables-and-signals.md § "A trigger's data").
  private func readEvent(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    guard let event else {
      throw Problem(
        check: "event-outside-on",
        message: "\(lookup.base) is read only in an ON, whose trigger's data it is, so it's never "
          + "stale or missing", location: location)
    }
    guard event.fields.contains(lookup.name) else {
      throw Problem(
        check: "unknown-field",
        message: "\(event.what) gives no \(lookup.name)"
          + (event.fields.isEmpty
            ? ": it has no data" : ": it gives \(event.fields.joined(separator: ", "))"),
        location: location)
    }
    guard let data = event.data else { return .reached(["read": .string(lookup.base)]) }
    return .value(data[lookup.name] ?? .null)
  }

  func isFoundText(_ read: String) -> Bool {
    guard let event, read.hasPrefix("event.") else { return false }
    return event.found.contains(String(read.dropFirst("event.".count)))
  }

  /// `${store.<name>}`: the store's folder, read only in a `LAUNCH` block, when the app
  /// reaches it; read in a build, it fails the plan, as a build step mounts a store instead
  /// (docs/wrapp/stores.md § "At launch").
  private func readStore(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    let id = try declared(lookup, at: location)
    // docs/check-ids.md § "`known-when-reached`" - a one-program LAUNCH's program and
    // arguments read nothing known when reached but `${platform.…}`, and it takes no
    // stores (docs/wrapp/instructions/launch.md § "LAUNCH").
    guard oneProgramLaunch == nil else {
      throw Problem(
        check: "known-when-reached",
        message: "\(lookup.base) is known only when the app is opened, and a one-program LAUNCH "
          + "takes no stores: a program that needs a store's folder is started by a LAUNCH "
          + "block's RUN", location: location)
    }
    guard inLaunch else {
      throw Problem(
        check: "wrong-context",
        message: "\(lookup.base) is read only in a LAUNCH block: a build's RUN mounts a "
          + "store instead, by a MOUNT store in its WITH", location: location)
    }
    storesRead.append((id, launchName(lookup)))
    return .reached(["read": .string(launchRead(lookup))])
  }

  /// docs/wrapp/value-expressions.md § "The Mac" - in a build, the Mac building; at
  /// launch, the Mac the app is opened on.
  private func readPlatform(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    if inLaunch && Self.platformValues.contains(lookup.name) {
      return .reached(["read": .string(lookup.base)])
    }
    switch lookup.name {
    case "arch": return .value(.string(mac.arch))
    case "macos": return .value(.string(mac.macos))
    default:
      throw Self.notAPlatformValue(lookup, at: location)
    }
  }

  static let platformValues = ["arch", "macos"]

  static func notAPlatformValue(_ lookup: Lookup, at location: SourceLocation) -> Problem {
    Problem(
      check: "undeclared-name",
      message: "\(lookup.base) isn't a platform value: there are platform.arch and "
        + "platform.macos", location: location)
  }

  /// An input's value; one nothing gives a value fails the plan at the first line that
  /// reads it (docs/wrapp/instructions/input.md § "Giving one").
  private func readInput(_ lookup: Lookup, at location: SourceLocation) throws(Problem)
    -> Evaluated
  {
    guard let id = declaration(lookup.modules, "input", lookup.name) else {
      throw undeclared(lookup, at: location)
    }
    try checkTaken(id, lookup, at: location)
    guard var slot = inputs[id] else { throw undeclared(lookup, at: location) }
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
    let known = ["input", "const", "var", "loop", "param", "handler", "error"]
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

extension Scope {
  /// One declared only in a branch the build didn't take has no value, so reading it is an
  /// error when the build is planned (docs/wrapp/blocks-and-scope.md § "In an `IF`").
  func checkTaken(_ id: DeclID, _ lookup: Lookup, at location: SourceLocation) throws(Problem) {
    guard notTaken.contains(id) else { return }
    throw Problem(
      check: "declared-in-branch-not-taken",
      message: "\(lookup.base) is declared only in a branch that doesn't run, or may not: an IF "
        + "branch this build doesn't take, or one of a launch's IF or TRY that isn't its every "
        + "branch, on line \(id.line), so it has no value here", location: location)
  }
}

extension Scope {
  /// `${error.…}`, read only in a `TRY`'s `ELSE`, in a launch: its `step`, `exit-code` and
  /// `message` (docs/wrapp/instructions/try.md § "TRY").
  func readFailure(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    guard inLaunch && tryElses > 0 else {
      throw Problem(
        check: "undeclared-name",
        message: "\(lookup.base) is read only in a TRY's ELSE, in a launch", location: location)
    }
    guard ["step", "exit-code", "message"].contains(lookup.name) else {
      throw Problem(
        check: "undeclared-name",
        message: "\(lookup.base) isn't part of a failure: there are error.step, error.exit-code "
          + "and error.message", location: location)
    }
    return .reached(["read": .string(lookup.base)])
  }
}

extension Scope {
  /// The declaration a lookup reads, one that has a value here.
  /// A name that stands for what only the top level's `FROM` gave it, read by a top-level
  /// statement that takes effect with a target (docs/wrapp/instructions/from.md § "FROM").
  func checkThroughFrom(_ key: String, at location: SourceLocation) throws(Problem) {
    if let id = fromOnly[key], names[key]?.id == id {
      throw Planning.readOnlyThroughFrom(key, at: location)
    }
  }

  func declared(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> DeclID {
    guard let id = declaration(lookup.modules, lookup.namespace, lookup.name) else {
      throw undeclared(lookup, at: location)
    }
    try checkThroughFrom(
      NameKey.value(lookup.modules, lookup.namespace, lookup.name), at: location)
    try checkTaken(id, lookup, at: location)
    return id
  }
}
