import WrappaExtensionKit
import WrappaSyntax

// A code instruction's signals: declared by its uses' `describe` answers, named as the
// build reads them, and read by `ON`s written above the use that declares them
// (docs/wrappfile/states-and-signals.md § "A code instruction's signals").
extension Planning {
  /// Whether any file registers a code instruction, whose uses may declare signals.
  var hasCodeInstructions: Bool { !program.code.registrations.isEmpty }

  /// An `ON SIGNAL` of a name no declaration makes is held until a use declares it, when a
  /// code instruction's use could: one read through a module that registers a code
  /// instruction, or, for a name alone, in a file that registers one itself, and that no
  /// `SIGNAL` in the file declares. True when it's held.
  /// docs/wrappfile/states-and-signals.md § "A code instruction's signals"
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
  private func registersCode(through modules: [String]) -> Bool {
    let prefix = modules.map { $0.uppercased() + "::" }.joined()
    return program.files[scope.file].instructions.contains { name, instruction in
      instruction.code != nil && name.hasPrefix(prefix)
        && !name.dropFirst(prefix.count).contains("::")
    }
  }

  /// Whether a `SIGNAL` anywhere in nodes declares a name, above or below.
  private static func declaresSignal(_ name: String, in nodes: [Node], depth: Int = 0) -> Bool {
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
      let fields = schema["properties"]?.objectValue ?? [:]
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

  /// The `ON`s still held once the plan is done name a signal nothing declared: an error
  /// where the plan reached every use; where lint couldn't plan it, unchecked
  /// (docs/wrappfile/states-and-signals.md § "A code instruction's signals").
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
}
