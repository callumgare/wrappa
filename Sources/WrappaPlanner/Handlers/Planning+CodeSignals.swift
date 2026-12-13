import WrappaExtensionKit
import WrappaSyntax

// A code instruction's signals: declared by its uses' `describe` answers, named as the
// build reads them, and read by `ON`s written above the use that declares them
// (docs/wrapp/states-and-signals.md § "A code instruction's signals").
extension Planning {
  /// Whether any file registers a code instruction, whose uses may declare signals.
  var hasCodeInstructions: Bool { !program.code.registrations.isEmpty }

  /// An `ON SIGNAL` of a name no declaration makes is held until a use declares it, when a
  /// code instruction's use could: one read through a module that registers a code
  /// instruction, or, for a name alone, in a file that registers one itself, and that no
  /// `SIGNAL` in the file declares. True when it's held.
  /// docs/wrapp/states-and-signals.md § "A code instruction's signals"
  mutating func holdForCode(_ listener: ActiveListener, name: String, at location: SourceLocation)
    -> Bool
  {
    let parts = name.components(separatedBy: "::")
    let modules = Array(parts.dropLast())
    guard hasCodeInstructions,
      scope.names[NameKey.value(modules, "signal", parts.last!)] == nil,
      registersCode(through: modules),
      !modules.isEmpty
        || !Self.declaresSignal(parts.last!, in: program.files[scope.file].tree.nodes)
    else { return false }
    if let declared = signals.byCode[name.lowercased()] {
      // Declared already by a use above it, in another stage: the same signal.
      var heard = listener
      resume(&heard, key: declared.key, name: name)
      return true
    }
    signals.held.append(
      HeldOn(listener: listener, name: name, at: location, counter: signals.counter))
    return true
  }

  /// Whether the file being planned registers a code instruction, or brings one through
  /// the modules named (`steam`, or `a::b` for one `a` imports), its own.
  func registersCode(through modules: [String]) -> Bool {
    let prefix = modules.map { $0.uppercased() + "::" }.joined()
    return program.files[scope.file].instructions.contains { name, instruction in
      instruction.code != nil && name.hasPrefix(prefix)
        && !name.dropFirst(prefix.count).contains("::")
    }
  }

  /// Whether a `SIGNAL` anywhere in nodes declares a name, above or below.
  static func declaresSignal(_ name: String, in nodes: [Node], depth: Int = 0) -> Bool {
    guard depth <= Binder.deepest else { return false }
    return nodes.contains { node in
      if node.keyword.uppercased() == "SIGNAL",
        node.firstPlainWord?.literal?.lowercased() == name.lowercased()
      {
        return true
      }
      return ([node.body ?? []] + node.branches.map(\.body)).contains {
        declaresSignal(name, in: $0, depth: depth + 1)
      }
    }
  }

  /// The signals a use's `describe` answer declares, each its data's schema, named
  /// through the module's namespace for a module's handler; two uses giving one different
  /// schemas fail the plan, as it's one signal. The `ON`s held for one start listening
  /// from their lines.
  mutating func declareCodeSignals(
    _ declared: JSONValue?, definition: Definition, useName: String, at location: SourceLocation
  ) {
    guard let declared = declared?.objectValue else { return }
    let parts = useName.components(separatedBy: "::").dropLast()
    let modules = definition.file == scope.file ? [] : parts.map { $0.lowercased() }
    for (own, schema) in declared.sorted(by: { $0.key < $1.key }) {
      let name = (modules.map { $0 + "::" }.joined() + own).lowercased()
      let fields = (schema["properties"]?.objectValue ?? [:]).mapValues {
        Schema(json: schema).part($0).json
      }
      guard schema.objectValue != nil else {
        refuse(useName, "the signal \(own)'s schema isn't an object", at: location)
        continue
      }
      if let existing = signals.byCode[name] {
        if existing.schema != schema {
          problems.append(
            Problem(
              check: "signal-schemas-differ",
              message: "\(useName) declares the signal \(name) with the schema \(schema.jsonText), "
                + "and a use above declared it with \(existing.schema.jsonText): it's one "
                + "signal, so its schema is one", location: location))
        }
        if let id = signals.decls[existing.key]?.id {
          scope.names[NameKey.value(modules, "signal", own)] = NameEntry(id: id)
        }
        continue
      }
      if scope.names[NameKey.value(modules, "signal", own)] != nil {
        problems.append(
          Problem(
            check: "declared-twice",
            message: "\(useName) declares the signal \(name), which a SIGNAL declares here already",
            location: location))
        continue
      }
      let id = DeclID(
        scope.file, SourceLocation(file: "signal:" + name, line: 0, column: 0),
        expansion: 0)
      let key = Self.signalKey(id)
      var decl = SignalDecl(
        key: key, id: id, name: scope.readPrefix + name, params: [], watcher: nil, fields: [],
        planned: nil, schema: schema, fieldKinds: fields, fieldDefaults: [:],
        context: signalContext, at: location, onAt: nil)
      decl.byCode = true
      signals.decls[key] = decl
      if !flow.inLaunch, !signals.order.contains(key) { signals.order.append(key) }
      // docs/wrapp/states-and-signals.md § "A code instruction's signals" - in a launch,
      // it's declared before the launch's first step, so an ON above the use hears it.
      if flow.inLaunch, !flow.launchOutside.contains(key) { flow.launchOutside.append(key) }
      scope.names[NameKey.value(modules, "signal", own)] = NameEntry(id: id)
      scope.signalFields[id] = fields.keys.sorted()
      signals.byCode[name] = (key, schema)
      for held in signals.held where held.name.lowercased() == name {
        var listener = held.listener
        let counter = signals.counter
        signals.counter = held.counter
        resume(&listener, key: key, name: held.name)
        signals.counter = counter
      }
      signals.held.removeAll { $0.name.lowercased() == name }
    }
  }

  /// A held `ON` listening to a signal now declared: from its line, as it would have.
  private mutating func resume(_ listener: inout ActiveListener, key: String, name: String) {
    guard let decl = signals.decls[key] else { return }
    let parts = name.components(separatedBy: "::")
    listener.context.names[NameKey.value(Array(parts.dropLast()), "signal", parts.last!)] =
      NameEntry(id: decl.id)
    listener.hears = .signal(key: key, id: decl.id)
    record(&listener, key: key, heard: decl.id)
    signals.active.append(listener)
  }

  /// The signals a use's answer declared, by the handler's own names: each as the plan
  /// names it, which declaration it is, and its schema.
  func codeSignalRefs(_ declared: JSONValue?, definition: Definition, useName: String)
    -> [String: CodeSignal]
  {
    guard let declared = declared?.objectValue else { return [:] }
    let parts = useName.components(separatedBy: "::").dropLast()
    let modules = definition.file == scope.file ? [] : parts.map { $0.lowercased() }
    var refs: [String: CodeSignal] = [:]
    for own in declared.keys {
      let name = (modules.map { $0 + "::" }.joined() + own).lowercased()
      guard let (key, schema) = signals.byCode[name], let decl = signals.decls[key] else {
        continue
      }
      refs[own] = CodeSignal(name: decl.name, key: key, schema: schema)
    }
    return refs
  }

  /// A launch's `ON SIGNAL` of a name no declaration makes, that a code instruction's use
  /// below may declare: held, and a placeholder put where it's written, replaced once the
  /// use declares it.
  /// docs/wrapp/states-and-signals.md § "A code instruction's signals" - checked once
  /// the uses are planned, a launch's included
  mutating func holdLaunchOn(_ node: BoundStatement, _ keyword: Keyword) -> PlannedStatement? {
    guard keyword.name == "ON SIGNAL", hasCodeInstructions,
      let word = node.syntax.firstPlainWord, let name = word.literal
    else { return nil }
    let parts = name.components(separatedBy: "::")
    let modules = Array(parts.dropLast())
    guard scope.names[NameKey.value(modules, "signal", parts.last!)] == nil,
      registersCode(through: modules),
      !modules.isEmpty
        || !Self.declaresSignal(parts.last!, in: program.files[scope.file].tree.nodes)
    else { return nil }
    let id = flow.heldLaunchOns.count + flow.plannedLaunchOns.count + 1
    flow.heldLaunchOns.append(
      HeldLaunchOn(node: node, keyword: keyword, name: name, names: scope.names, id: id))
    var placeholder = launchNodeShell(node, "ON")
    placeholder.launchFields["held-on"] = .number(Double(id))
    return placeholder
  }

  /// The launch's `ON`s held for a signal a use has now declared, planned with the names
  /// they could read where they're written, and the signal.
  mutating func planHeldLaunchOns() async {
    guard flow.inLaunch, !flow.heldLaunchOns.isEmpty else { return }
    var still: [HeldLaunchOn] = []
    for held in flow.heldLaunchOns {
      let parts = held.name.components(separatedBy: "::")
      let key = NameKey.value(Array(parts.dropLast()), "signal", parts.last!)
      guard let entry = scope.names[key] else {
        still.append(held)
        continue
      }
      let current = scope.names
      scope.names = held.names
      scope.names[key] = entry
      if let planned = await launchOn(held.node, held.keyword) {
        flow.plannedLaunchOns[held.id] = planned
      } else {
        flow.plannedLaunchOns[held.id] = PlannedStatement(
          keyword: "", options: [], arguments: [], at: held.node.syntax.location)
      }
      scope.names = current
    }
    flow.heldLaunchOns = still
  }

  /// Puts each held `ON` in its placeholder's place, once the launch is planned; one still
  /// held names a signal nothing declared.
  mutating func placeHeldLaunchOns(_ steps: [PlannedStatement]) -> [PlannedStatement] {
    for held in flow.heldLaunchOns {
      problems.append(
        Problem(
          check: "undeclared-name",
          message: "no signal \(held.name) is declared: neither a SIGNAL nor a code "
            + "instruction's use declares one",
          location: held.node.syntax.firstPlainWord?.location
            ?? held.node.syntax.location))
    }
    flow.heldLaunchOns = []
    let planned = flow.plannedLaunchOns
    flow.plannedLaunchOns = [:]
    func place(_ steps: [PlannedStatement]) -> [PlannedStatement] {
      steps.compactMap { step in
        if let id = step.launchFields["held-on"]?.numberValue {
          guard let on = planned[Int(id)], !on.keyword.isEmpty else { return nil }
          return on
        }
        var step = step
        step.body = step.body.map(place)
        step.branches = step.branches?.map {
          PlannedBranch(condition: $0.condition, body: place($0.body))
        }
        step.codeSteps = step.codeSteps.map(place)
        return step
      }
    }
    return place(steps)
  }

  /// The `ON`s still held once the plan is done name a signal nothing declared: an error
  /// where the plan reached every use; where lint couldn't plan it, unchecked
  /// (docs/wrapp/states-and-signals.md § "A code instruction's signals").
  mutating func endHeldSignals() {
    for held in signals.held {
      if scope.lint && scope.readsUngiven {
        unchecked.append(
          UncheckedUse(
            keyword: "ON SIGNAL \(held.name)",
            reason: "no SIGNAL declares \(held.name), and a code instruction's use may, which "
              + "lint can't plan without the inputs it reads",
            location: held.listener.node.syntax.location))
      } else {
        problems.append(
          Problem(
            check: "undeclared-name",
            message: "no signal \(held.name) is declared: neither a SIGNAL nor a code "
              + "instruction's use declares one", location: held.at))
      }
    }
    signals.held = []
  }

  /// Each execute step of a use, in a launch's steps or the stage's from `before`, given
  /// the signals the use declared.
  /// docs/extensions/extension-protocol.md § "`trigger`: a code instruction's signal" -
  /// each execute step may trigger the signals its use declared, by the handler's names
  mutating func attachCodeSignals(
    _ signals: JSONValue?, definition: Definition, useName: String,
    launchSteps: inout [PlannedStatement], from before: Int
  ) {
    let declared = codeSignalRefs(signals, definition: definition, useName: useName)
    guard !declared.isEmpty else { return }
    for index in launchSteps.indices where launchSteps[index].execute != nil {
      launchSteps[index].execute?.signals = declared
    }
    for index in steps.indices.dropFirst(before) where steps[index].execute != nil {
      steps[index].execute?.signals = declared
    }
  }
}
