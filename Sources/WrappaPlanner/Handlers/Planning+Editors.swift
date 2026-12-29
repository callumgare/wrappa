import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A registered editor: its `REGISTER EDITOR` read, and an `EDIT` of its options planned
// with the steps its `describe` answers, part of the `EDIT`'s step.
// - docs/extensions/extension-points.md § "REGISTER EDITOR"
// - docs/extensions/protocol/actions.md § "The actions"
// - docs/wrapp/instructions/edit.md § "EDIT"
extension Planning {
  /// `EDIT`'s own options and wrappa's editors', registered before anything
  /// (docs/extensions/extension-points.md § "REGISTER EDITOR").
  static let editOwnOptions: Set<String> = ["create", "ini", "keys-must-exist", "plist"]

  /// The scope check's part: each `--option` registered as a global name, so one another
  /// editor in what a stage has, or one of `EDIT`'s own, is declared twice.
  mutating func checkEditorRegistration(_ node: Node, file: Int, names: inout NameTable) {
    for name in Registration.written(node)["option"] ?? [] {
      let location =
        node.items.lazy.compactMap { item -> SourceLocation? in
          guard case .option(let option) = item, option.name == "option",
            case .word(let word)? = option.value, word.literal == name
          else { return nil }
          return option.location
        }.first ?? node.location
      if Self.editOwnOptions.contains(name) {
        problems.append(
          Problem(
            check: "declared-twice",
            message: "--\(name) is EDIT's own, or one of wrappa's editors': an editor can't "
              + "register it", location: location))
        continue
      }
      declare(
        "editor." + name, file: file, at: location, names: &names,
        what: "the editor option --\(name)")
    }
  }

  /// A `REGISTER EDITOR` reached: its options, and its default target read where it's
  /// registered, a path in the app. False when that fails, which is reported.
  mutating func planEditorRegister(
    _ registration: inout Registration, _ syntax: Node, id: DeclID
  ) -> Bool {
    registration.options = Registration.written(syntax)["option"] ?? []
    for case .option(let option) in syntax.items where option.name == "default-target" {
      guard
        let value = optionValue(option, .text(.anyPath)), let text = value.stringValue
      else { return false }
      do {
        registration.defaultTarget = try AppPath.normalize(text)
      } catch {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "--default-target=\(text) is a path in the app: \(error)",
            location: option.location))
        return false
      }
    }
    return true
  }

  /// The editor an `EDIT`'s options choose, or nil when none is chosen; each option no
  /// editor takes, and options of two editors, reported (`unknown-option`,
  /// `two-editors`), with `failed` set.
  mutating func chosenEditor(
    _ bound: BoundStatement, editors: [(by: String, options: [String])], failed: inout Bool
  ) -> Int? {
    let foreign = bound.options.filter { !$0.declared }
    guard !foreign.isEmpty else { return nil }
    var chosen: [Int] = []
    for option in foreign {
      guard let index = editors.firstIndex(where: { $0.options.contains(option.name) }) else {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "EDIT --\(option.name): no editor in the stage takes it, above the EDIT",
            location: option.location))
        failed = true
        continue
      }
      if !chosen.contains(index) { chosen.append(index) }
    }
    if failed { return nil }
    let own = bound.options.contains { $0.declared && ["ini", "plist"].contains($0.name) }
    if chosen.count > 1 || own {
      let names = chosen.map { "--" + editors[$0].options[0] } + (own ? ["--ini or --plist"] : [])
      problems.append(
        Problem(
          check: "two-editors",
          message: "EDIT uses one editor: \(names.joined(separator: " and ")) are two editors'; "
            + "give each its own EDIT", location: bound.syntax.location))
      failed = true
      return nil
    }
    return chosen.first
  }

  /// An `EDIT`'s target: as written, a path in the app normalized, or the editor's default
  /// one. Nil when there's none or it isn't a path, which is reported.
  private mutating func editorTarget(
    _ written: JSONValue?, _ registration: Registration, at: SourceLocation
  ) -> JSONValue? {
    guard let written else {
      if let defaultTarget = registration.defaultTarget { return .string(defaultTarget) }
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "EDIT needs its target: the editor \(registration.by) has no default target",
          location: at))
      return nil
    }
    guard let text = written.stringValue, !text.contains("://") else { return written }
    do {
      return .string(try AppPath.normalize(text))
    } catch {
      problems.append(Problem(check: "wrong-kind", message: "\(error)", location: at))
      return nil
    }
  }

  /// An `EDIT` of a registered editor's options: its target, or the editor's default one,
  /// shown as its argument; the editor asked `describe` and its steps planned, part of
  /// the step. Nil when that fails, which is reported; in lint, where lint's walk asked
  /// it, it isn't asked again.
  mutating func editorHandling(_ bound: BoundStatement, _ planned: inout PlannedUse) async
    -> PlannedHandling??
  {
    let registrations = visibleRegistrations(.editor)
    var failed = false
    guard
      let index = chosenEditor(
        bound, editors: registrations.map { ($0.by, $0.options) }, failed: &failed)
    else { return failed ? .some(nil) : nil }
    let registration = registrations[index]
    let at = bound.syntax.location
    guard let target = editorTarget(planned.use.arguments.first, registration, at: at)
    else { return .some(nil) }
    planned.use.arguments = [target]
    planned.arguments = [planned.arguments.first ?? at]
    // What follows each option's = is the editor's to read, as text, in the order written.
    var options: [JSONValue] = []
    for option in bound.options where !option.declared {
      var json: [String: JSONValue] = ["name": .string(option.name)]
      if let value = option.value {
        guard
          let known = known(value, schema: .any, slot: "--\(option.name)", at: option.location)
        else { return .some(nil) }
        json["value"] = known.stringValue.map(JSONValue.string) ?? .string(known.jsonText)
        planned.use.options.append(.init(name: option.name, value: json["value"]))
      } else {
        planned.use.options.append(.init(name: option.name, value: nil))
      }
      planned.options.append(option.location)
      options.append(.object(json))
    }
    planned.foreign = []
    // docs/cli/lint.md § "What it checks" - where lint plans, its editors are asked in the plan
    // phase too, with the variables as they stand: every option's value is known here.
    guard let implementation = registration.implementation else {
      return .some(PlannedHandling(point: .editor, by: registration.by, handler: nil, steps: []))
    }
    let create = planned.use.options.contains { $0.name == "create" && $0.value != false }
    var context = runnerContext(registration)
    // A core module's handler is told where its use was written, outermost first, as a
    // code instruction's is (docs/internals/handlers.md § "What a core module is given" - a core
    // module's plan body).
    if implementation.core != nil {
      let written = expansion.uses.first ?? at
      context["at"] = ["file": .string(written.file), "line": .number(Double(written.line))]
    }
    let properties: [String: JSONValue] = [
      "target": target, "options": .array(options), "create": .bool(create),
      "context": .object(context),
    ]
    let useName = "EDIT (edited by \(registration.by))"
    guard
      let answer = await ask(
        implementation, provider: .editor, action: "describe", phase: .plan, name: nil,
        properties: properties, useName: useName, at: at)
    else { return .some(nil) }
    guard case .array(let answered)? = answer["statements"] else {
      refuse(useName, "its handler answered with no statements", at: at)
      return .some(nil)
    }
    let handler = Self.plannedHandler(implementation)
    var values = CodeUseValues()
    guard
      let made = await plannedHandlerAnswer(
        answered, keyword: "EDIT", provider: .editor, registration: registration,
        handler: handler, values: &values, useName: useName, at: at)
    else { return .some(nil) }
    // docs/extensions/protocol/actions.md § "The actions" - an editor's sets and
    // warnings, as an instruction's.
    applySets(answer["sets"], file: registration.file, useName: useName, at: at)
    handlerWarnings(answer, implementation: implementation, useName: useName, at: at)
    return .some(
      Self.lifted(
        PlannedHandling(point: .editor, by: registration.by, handler: handler, steps: made)))
  }

  /// An `EDIT` of a registered editor's options in a `LAUNCH` block: a target it names
  /// keeps `EDIT`'s rules (one known when planned in a store, one known only when reached
  /// sent `{"unknown": …}`, its store the launch's); with none, the editor's default
  /// target, a path in the app it places where its module says. Nil when it's no editor's;
  /// `.some(nil)` when it failed, which was reported
  /// (docs/extensions/extension-points.md § "REGISTER EDITOR").
  mutating func launchEditorEdit(_ node: BoundStatement) async -> PlannedStatement?? {
    let registrations = visibleRegistrations(.editor)
    var failed = false
    guard
      let index = chosenEditor(
        node, editors: registrations.map { ($0.by, $0.options) }, failed: &failed)
    else { return failed ? .some(nil) : nil }
    let registration = registrations[index]
    let at = node.syntax.location
    var values = CodeUseValues()
    var step = launchNodeShell(node, "EDIT")
    guard
      let target = launchEditorTarget(node, registration, values: &values, step: &step)
    else { return .some(nil) }
    var options: [JSONValue] = []
    var create = false
    for option in node.options {
      var tagged: JSONValue?
      if let value = option.value {
        guard let made = launchValue(value) else { return .some(nil) }
        tagged = made
      }
      step.options.append(.init(name: option.name, value: tagged))
      if option.declared {
        if option.name == "create" { create = tagged?["value"] != false }
        continue
      }
      var json: [String: JSONValue] = ["name": .string(option.name)]
      if let tagged, let value = option.value {
        if let known = tagged["value"] {
          json["value"] = known.stringValue.map(JSONValue.string) ?? .string(known.jsonText)
        } else {
          let source = Self.sourceText(value)
          values.unknowns[source] = tagged["expression"] ?? tagged
          json["value"] = ["unknown": .string(source)]
        }
      }
      options.append(.object(json))
    }
    guard let implementation = registration.implementation else { return .some(nil) }
    let useName = "EDIT (edited by \(registration.by))"
    guard
      let answer = await ask(
        implementation, provider: .editor, action: "describe", phase: .plan, name: nil,
        properties: [
          "target": target, "options": .array(options), "create": .bool(create),
          "context": .object(runnerContext(registration)),
        ], useName: useName, at: at)
    else { return .some(nil) }
    guard case .array(let answered)? = answer["statements"] else {
      refuse(useName, "its handler answered with no statements", at: at)
      return .some(nil)
    }
    let handler = Self.plannedHandler(implementation)
    guard
      let made = await plannedHandlerAnswer(
        answered, keyword: "EDIT", provider: .editor, registration: registration,
        handler: handler, values: &values, useName: useName, at: at)
    else { return .some(nil) }
    step.handledBy = [
      Self.lifted(
        PlannedHandling(point: .editor, by: registration.by, handler: handler, steps: made))
    ]
    return .some(step)
  }

  /// A launch's `EDIT`'s target as its editor is sent it, and as its step shows it; nil
  /// when it's wrong, which was reported.
  private mutating func launchEditorTarget(
    _ node: BoundStatement, _ registration: Registration, values: inout CodeUseValues,
    step: inout PlannedStatement
  ) -> JSONValue? {
    let at = node.syntax.location
    let target: JSONValue
    if let written = node.arguments.first {
      guard let tagged = launchValue(written.value) else { return nil }
      if let known = tagged["value"] {
        guard let text = known.stringValue,
          checkLaunchEditTarget(text, names: [], at: at)
        else { return nil }
        target = known
      } else {
        let expression = tagged["expression"] ?? tagged
        guard markReachedStore(expression, at: at) else { return nil }
        let source = Self.sourceText(written.value)
        values.unknowns[source] = expression
        target = ["unknown": .string(source)]
      }
      step.arguments = [tagged]
    } else if let defaultTarget = registration.defaultTarget {
      target = .string(defaultTarget)
      step.arguments = [["value": target]]
    } else {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "EDIT needs its target: the editor \(registration.by) has no default target",
          location: at))
      return nil
    }
    return target
  }
}
