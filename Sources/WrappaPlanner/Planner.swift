import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What planning is given: the Wrappfile, what the caller allows and gives, and the Mac
/// it's planned for (docs/execution-model.md § "The phases" - planning may read the
/// inputs and the Mac's facts).
package struct PlanningRequest: Sendable {
  /// The Wrappfile, absolute.
  package var wrappfile: URL
  package var target: String?
  package var access: Access
  /// The caller's app id, which wins over `APP --default-id`.
  package var appID: String?
  /// The caller's icon, an absolute path, which wins over `APP --icon`.
  package var icon: String?
  /// The Mac it's planned for.
  package var mac: Mac
  /// The launcher's revision, recorded as the app's executable.
  package var launcherRevision: String
  /// wrappa's own revision.
  package var wrappaRevision: String

  package init(
    wrappfile: URL, target: String? = nil, access: Access = Access(), appID: String? = nil,
    icon: String? = nil, mac: Mac, launcherRevision: String, wrappaRevision: String
  ) {
    self.wrappfile = wrappfile
    self.target = target
    self.access = access
    self.appID = appID
    self.icon = icon
    self.mac = mac
    self.launcherRevision = launcherRevision
    self.wrappaRevision = wrappaRevision
  }
}

/// The facts about a Mac a plan reads (`${platform.…}`), given rather than read, so a plan
/// is the same wherever it's made from the same facts.
public struct Mac: Sendable, Hashable {
  public var arch: String
  public var macos: String
  public var home: String

  public init(arch: String, macos: String, home: String) {
    self.arch = arch
    self.macos = macos
    self.home = home
  }
}

/// A plan that couldn't be made: every problem found.
public struct PlanningFailed: Error, Sendable {
  public var problems: [Problem]
}

/// Works a Wrappfile out into a plan (docs/building/planning.md).
package enum Planner {
  package static func plan(_ request: PlanningRequest) async throws(PlanningFailed) -> Plan {
    let text: String
    do {
      text = try String(contentsOf: request.wrappfile, encoding: .utf8)
    } catch {
      throw PlanningFailed(problems: [
        Problem(
          check: "file-missing",
          message:
            "can't read \(request.wrappfile.path(percentEncoded: false)): \(error.localizedDescription)",
          location: nil)
      ])
    }
    var planning = Planning(request: request)
    return try await planning.plan(text: text)
  }
}

/// One planning run's state.
struct Planning {
  let request: PlanningRequest
  let signatures = Signatures()
  var problems: [Problem] = []
  var steps: [PlannedStep] = []
  var app = AppRecord()
  var launch: PlannedLaunch?

  init(request: PlanningRequest) {
    self.request = request
  }

  /// The Wrappfile's path as `at.file` gives it: from the folder of the Wrappfile the
  /// build was given (docs/building/planning.md § "Its schema").
  var fileName: String { request.wrappfile.lastPathComponent }
  var folder: URL { request.wrappfile.deletingLastPathComponent() }

  mutating func plan(text: String) async throws(PlanningFailed) -> Plan {
    if let target = request.target {
      problems.append(
        Problem(
          check: "not-yet-supported", message: "--target \(target): stages come with M2c",
          location: nil))
    }
    let tree = Parser.parse(text, file: fileName, signatures: signatures)
    problems += tree.problems.map {
      Problem(check: $0.check, message: $0.message, location: $0.location)
    }
    // The default build: the top level is one stage, from an empty tree
    // (docs/execution-model.md § "Without one").
    for node in tree.nodes {
      await planNode(node)
    }
    if launch == nil && problems.isEmpty {
      problems.append(
        Problem(
          check: "no-launch",
          message: "nothing says what the app runs: give it a LAUNCH",
          location: nil))
    }
    if !problems.isEmpty {
      throw PlanningFailed(problems: problems)
    }
    return Plan(
      target: nil,
      app: PlannedApp(
        id: request.appID ?? app.defaultID, name: app.name, icon: request.icon ?? app.icon,
        launcherRevision: request.launcherRevision,
        entitlements: Array(Set(app.entitlements)).sorted()),
      stages: [PlannedStage(name: nil, steps: steps)],
      launch: launch, warnings: [], wrappa: request.wrappaRevision)
  }

  mutating func planNode(_ node: Node) async {
    let keyword = node.keyword.uppercased()
    if let asName = node.asName {
      problems.append(
        Problem(
          check: "unexpected-as", message: "\(keyword) doesn't return anything to name",
          location: asName.location))
    }
    if node.body != nil, keyword != "LAUNCH" {
      problems.append(
        Problem(
          check: "not-yet-supported", message: "\(keyword)'s block comes with M2",
          location: node.location))
    }
    switch keyword {
    case "LAUNCH":
      planLaunch(node)
    default:
      guard let instruction = signatures.instruction(keyword) else {
        problems.append(
          Problem(
            check: "unknown-instruction",
            message: "\(node.keyword) isn't an instruction wrappa knows", location: node.location)
        )
        return
      }
      await planInstruction(instruction, node)
    }
  }

  /// `LAUNCH <program> [<argument>…]`: its first word the program, the rest its
  /// arguments, an option-looking word among them as written
  /// (docs/wrappfile/syntax.md § "Options" - before a LAUNCH's program).
  mutating func planLaunch(_ node: Node) {
    if node.body != nil {
      problems.append(
        Problem(
          check: "not-yet-supported", message: "LAUNCH's block form comes with M4",
          location: node.location))
      return
    }
    var words: [JSONValue] = []
    for item in node.items {
      switch item {
      case .word(let word):
        guard let text = textOf(word) else { return }
        words.append(.string(text))
      case .option(let option):
        guard words.isEmpty == false else {
          problems.append(
            Problem(
              check: "unknown-option", message: "LAUNCH has no option --\(option.name)",
              location: option.location))
          return
        }
        guard let text = optionText(option) else { return }
        words.append(.string(text))
      }
    }
    guard let program = words.first?.stringValue else {
      problems.append(
        Problem(
          check: "wrong-argument-count", message: "LAUNCH needs a program",
          location: node.location))
      return
    }
    let path: String
    if program.hasPrefix("/") {
      path = URL(fileURLWithPath: program).standardizedFileURL.path(percentEncoded: false)
    } else {
      do {
        path = try AppPath.normalize(program)
      } catch {
        problems.append(
          Problem(check: "wrong-kind", message: "\(error)", location: node.location))
        return
      }
    }
    // The last LAUNCH reached wins (docs/wrappfile/instructions.md § "LAUNCH").
    launch = PlannedLaunch(program: path, arguments: Array(words.dropFirst()), at: node.location)
  }

  /// An option among a LAUNCH's arguments, as the word it was written as.
  mutating func optionText(_ option: OptionItem) -> String? {
    switch option.value {
    case nil: return "--\(option.name)"
    case .word(let word):
      guard let text = textOf(word) else { return nil }
      return "--\(option.name)=\(text)"
    case .expression(let expression):
      problems.append(notYet("an expression (\(expression.text))", expression.location))
      return nil
    }
  }

  /// A word's text; a `${…}` in it isn't supported until values come (M2b).
  mutating func textOf(_ word: Word) -> String? {
    var text = ""
    for piece in word.pieces {
      switch piece {
      case .text(let piece): text += piece
      case .value(let expression):
        problems.append(notYet("${\(expression.text)}", expression.location))
        return nil
      }
    }
    return text
  }

  func notYet(_ what: String, _ location: SourceLocation) -> Problem {
    Problem(
      check: "not-yet-supported", message: "\(what): values come with M2b", location: location)
  }

  mutating func planInstruction(_ instruction: any WrappaInstruction.Type, _ node: Node) async {
    let signature = instruction.signature
    guard let (use, optionLocations, argumentLocations) = bind(node, to: signature) else {
      return
    }
    let made: any WrappaInstruction
    do {
      made = try instruction.make(use)
    } catch {
      for problem in error.problems {
        let location =
          problem.option.map { optionLocations[$0] } ?? problem.argument.flatMap {
            $0 < argumentLocations.count ? argumentLocations[$0] : nil
          } ?? node.location
        problems.append(Problem(check: problem.check, message: problem.message, location: location))
      }
      return
    }
    let context = PlanStepContext(request: request, folder: folder, at: node.location)
    do {
      try await made.body(context)
    } catch let problem as Problem {
      problems.append(problem)
      return
    } catch {
      problems.append(
        Problem(
          check: "refused", message: "\(signature.keyword): \(error)", location: node.location))
      return
    }
    if let record = await context.app {
      merge(record)
      return
    }
    steps.append(
      PlannedStep(
        keyword: signature.keyword,
        options: use.options.map { .init(name: $0.name, value: $0.value) },
        arguments: use.arguments, at: node.location))
  }

  /// Each value an `APP` gives replaces the last, but `--entitlement`, which adds up
  /// (docs/wrappfile/instructions.md § "APP").
  mutating func merge(_ record: AppRecord) {
    app.defaultID = record.defaultID ?? app.defaultID
    app.name = record.name ?? app.name
    if let icon = record.icon {
      app.icon = icon
      app.iconChecksum = record.iconChecksum
    }
    app.entitlements += record.entitlements
  }

  /// A node's options and arguments, each value read by its slot's kind
  /// (docs/wrappfile/types.md § "A value in a word"), and paths written in full.
  mutating func bind(_ node: Node, to signature: Signature) -> (
    InstructionUse, [SourceLocation], [SourceLocation]
  )? {
    var options: [InstructionUse.GivenOption] = []
    var optionLocations: [SourceLocation] = []
    var arguments: [JSONValue] = []
    var argumentLocations: [SourceLocation] = []
    let argumentSlots = signature.arguments
    var failed = false
    for item in node.items {
      switch item {
      case .option(let option):
        let schema = signature.option(named: option.name)?.schema
        let itemSchema =
          signature.option(named: option.name)?.repeats == true ? schema?.items : schema
        var value: JSONValue?
        switch option.value {
        case nil: value = nil
        case .word(let word):
          guard let text = textOf(word) else {
            failed = true
            continue
          }
          value = read(text, as: itemSchema ?? .text)
        case .expression(let expression):
          problems.append(notYet("an expression (\(expression.text))", expression.location))
          failed = true
          continue
        }
        options.append(.init(name: option.name, value: value))
        optionLocations.append(option.location)
      case .word(let word):
        guard let text = textOf(word) else {
          failed = true
          continue
        }
        let slot =
          argumentSlots.indices.contains(arguments.count)
          ? argumentSlots[arguments.count] : argumentSlots.last
        let schema = slot.map { $0.variadic ? ($0.schema.items ?? .any) : $0.schema } ?? .text
        arguments.append(fullForm(read(text, as: schema), schema: schema, at: word.location))
        argumentLocations.append(word.location)
      }
    }
    if let raw = node.raw {
      var parts: [WrappaExtensionKit.RawCommand.Part] = []
      for part in raw.parts {
        switch part {
        case .text(let text): parts.append(.text(text))
        case .value(let expression, _):
          problems.append(notYet("${\(expression.text)}", expression.location))
          failed = true
        }
      }
      arguments.append(WrappaExtensionKit.RawCommand(parts: parts).json)
      argumentLocations.append(raw.location)
    }
    if let assignment = node.assignment {
      problems.append(
        Problem(
          check: "not-yet-supported", message: "\(signature.keyword) takes no = value",
          location: assignment.location))
      failed = true
    }
    if failed { return nil }
    return (
      InstructionUse(options: options, arguments: arguments), optionLocations, argumentLocations
    )
  }

  /// A word's value for a slot: text for a slot of text, or of text with a meaning;
  /// otherwise read as JSON, and as text for a slot of any kind if it isn't JSON.
  func read(_ text: String, as schema: Schema) -> JSONValue {
    if schema.takesText { return .string(text) }
    if let value = try? JSONValue(json: text) { return value }
    return .string(text)
  }

  /// Paths written in full (docs/building/planning.md - "Every path comes out in full
  /// form"): one of the Mac's absolute, one in the app normalized.
  mutating func fullForm(_ value: JSONValue, schema: Schema, at location: SourceLocation)
    -> JSONValue
  {
    guard let text = value.stringValue else { return value }
    switch schema.meaning {
    case .hostRelativePath where !text.contains("://"):
      return .string(HostPath.full(text, folder: folder))
    case .wrappRelativePath:
      do {
        return .string(try AppPath.normalize(text))
      } catch {
        problems.append(Problem(check: "wrong-kind", message: "\(error)", location: location))
        return value
      }
    default:
      return value
    }
  }
}
