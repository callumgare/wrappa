import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A command runner as lint sees it: registered above a `RUN` in its file, or in a module
/// the file imports above it.
struct LintRunner {
  var by: String
  var match: NSRegularExpression?
  var to: String?
  var implementation: HandlerImplementation?
  var isBlock: Bool
}

// `wrappa lint` asks each executable command runner about the commands it may take, in the
// `lint` phase, in stages it can't plan and branches a plan wouldn't take, as it asks a code
// instruction's uses (docs/extensions/executable-handlers.md § "When it's linted",
// docs/extensions/protocol/actions.md § "The `lint` phase"). What lint can't know is
// marked unknown in the command and its options; a runner registered in the file above the
// command, or at the top level of a module imported above it, is asked, newest first.
extension Planning {
  /// Asks the runners about each well-formed `RUN` and `START` in every file.
  mutating func lintRunners() async {
    for index in program.files.indices {
      var runners: [LintRunner] = []
      await lintRunners(
        program.files[index].bound.nodes, file: index, LintPlace(), runners: &runners, depth: 0)
    }
  }

  private mutating func lintRunners(
    _ nodes: [BoundStatement], file: Int, _ place: LintPlace, runners: inout [LintRunner],
    depth: Int
  ) async {
    guard depth <= Binder.deepest else { return }
    for node in nodes {
      var inner = place
      guard case .keyword(let keyword) = node.meaning else { continue }
      switch keyword.name {
      case "REGISTER COMMAND-RUNNER":
        if let runner = lintRunner(node, file: file) { runners.append(runner) }
        continue
      case "USE":
        if let module = program.files[file].imports[node.syntax.location] {
          runners += moduleRunners(module, depth: depth + 1)
        }
        continue
      case "RUN", "START":
        if node.isWellFormed { await lintCommand(node, file: file, place, runners: runners) }
        continue
      case "STAGE":
        if let name = node.syntax.firstPlainWord?.literal {
          inner.stage =
            graph.stages[StageKey(file: file, name: name.lowercased())]?.display ?? name
        }
      case "LAUNCH":
        inner.inLaunch = true
        inner.stage = nil
      case _ where keyword.words[0] == "REGISTER":
        // A handler's block is planned where it's used, with that use's runners.
        continue
      default:
        break
      }
      for body in [node.body ?? []] + node.branches {
        var scoped = runners
        await lintRunners(body, file: file, inner, runners: &scoped, depth: depth + 1)
      }
    }
  }

  /// The runners a module registers at its top level, and those of the modules it imports
  /// above them, in order.
  private mutating func moduleRunners(_ file: Int, depth: Int) -> [LintRunner] {
    guard depth <= Binder.deepest else { return [] }
    var runners: [LintRunner] = []
    for node in program.files[file].bound.nodes {
      guard case .keyword(let keyword) = node.meaning else { continue }
      if keyword.name == "REGISTER COMMAND-RUNNER", let runner = lintRunner(node, file: file) {
        runners.append(runner)
      } else if keyword.name == "USE",
        let module = program.files[file].imports[node.syntax.location]
      {
        runners += moduleRunners(module, depth: depth + 1)
      }
    }
    return runners
  }

  /// A registration as lint uses it; nil for one whose line is wrong, which the scope
  /// check reports, or whose program can't be read, which planning reports.
  private func lintRunner(_ node: BoundStatement, file: Int) -> LintRunner? {
    let syntax = node.syntax
    guard Registration.problems("REGISTER COMMAND-RUNNER", syntax).isEmpty else { return nil }
    let options = Registration.written(syntax)
    var runner = LintRunner(
      by: registrationName(file: file, line: syntax.location.line),
      match: options["match"]?.first.flatMap(Registration.pattern), to: options["to"]?.first,
      isBlock: syntax.body != nil)
    if !runner.isBlock && runner.to == nil {
      let words = syntax.items.compactMap { if case .word(let word) = $0 { word } else { nil } }
      guard let path = words.last?.literal,
        let implementation = try? HandlerImplementation.read(
          path: path, checksum: options["checksum"]?.first, folder: program.files[file].folder,
          access: request.access, arch: request.mac.arch, searchPath: request.searchPath,
          copies: request.handlerCopies, core: request.coreHandlers)
      else { return nil }
      runner.implementation = implementation
    }
    return runner
  }

  /// A command as lint knows it: each value read from no name written into its text, the
  /// rest unknown, as written.
  private static func lintCommand(_ raw: WrappaSyntax.RawCommand) -> RunnerCommand {
    var pieces: [RunnerCommand.Piece] = []
    for part in raw.parts {
      switch part {
      case .text(let text): pieces.append(.text(text))
      case .value(let expression, let quoting):
        let known = lintValue(.expression(expression))
        let quoted = WrappaExtensionKit.RawCommand.Quoting(rawValue: quoting.rawValue) ?? .none
        if known["unknown"] == nil,
          let text = try? WrappaExtensionKit.RawCommand(parts: [.value(known, quoting: quoted)])
            .shellText()
        {
          pieces.append(.text(text))
        } else {
          let source = "${\(expression.text)}"
          pieces.append(.unknown(source, .value(["unknown": .string(source)], quoting: quoted)))
        }
      }
    }
    return RunnerCommand(pieces)
  }

  /// One command asked about, newest runner first, until one runs it itself or none takes
  /// it; a runner that runs it is asked for its steps. What fails is reported, and what
  /// planning would report (a cycle, a block's options) is left to it.
  private mutating func lintCommand(
    _ node: BoundStatement, file: Int, _ place: LintPlace, runners: [LintRunner]
  ) async {
    guard let raw = node.syntax.raw, !runners.isEmpty else { return }
    let at = node.syntax.location
    let keyword = node.syntax.keyword.uppercased()
    var command = Self.lintCommand(raw)
    var chain = [command.flat]
    let context: JSONValue = [
      "used-in": place.inLaunch ? "launch" : "build",
      "stage": place.stage.map(JSONValue.string) ?? .null,
      "folder": .string(Self.folderText(program.files[file].folder)),
    ]
    rewriting: while chain.count <= Self.resolvingLimit {
      for runner in runners.reversed() {
        let flat = command.flat
        var matched: NSTextCheckingResult?
        if let match = runner.match {
          let range = NSRange(flat.startIndex..., in: flat)
          guard let found = match.firstMatch(in: flat, options: [.anchored], range: range) else {
            continue
          }
          matched = found
        }
        if let to = runner.to, let matched, let span = Range(matched.range, in: flat) {
          let count = flat.distance(from: flat.startIndex, to: span.upperBound)
          command = RunnerCommand(
            [.text(Self.replacing(to, found: matched, in: flat))] + command.dropping(count).pieces)
          guard !chain.contains(command.flat) else { return }
          chain.append(command.flat)
          continue rewriting
        }
        guard let implementation = runner.implementation else { return }
        guard
          let answer = await ask(
            implementation, provider: .commandRunner, action: "resolve", phase: .lint, name: nil,
            properties: ["command": command.sent, "context": context],
            useName: "the command runner \(runner.by)", at: at)
        else { return }
        if answer["handle"] == true {
          await lintDescribe(
            node, keyword: keyword, command: command, runner: runner,
            implementation: implementation, context: context)
          return
        }
        guard let answered = answer["command"], answered != .null else { continue }
        guard let next = command.reading(answered), !chain.contains(next.flat) else { return }
        command = next
        chain.append(next.flat)
        continue rewriting
      }
      await lintLaterLines(raw, keyword: keyword, runners: runners, context: context)
      return
    }
  }

  /// Each line of a block after its first, which no runner may take
  /// (docs/wrapp/syntax.md § "A command as a block").
  private mutating func lintLaterLines(
    _ raw: WrappaSyntax.RawCommand, keyword: String, runners: [LintRunner], context: JSONValue
  ) async {
    for line in raw.block?.laterLines ?? [] {
      let command = Self.lintCommand(line)
      let flat = command.flat
      for runner in runners.reversed() {
        if let match = runner.match {
          let range = NSRange(flat.startIndex..., in: flat)
          guard match.firstMatch(in: flat, options: [.anchored], range: range) != nil else {
            continue
          }
        }
        if let implementation = runner.implementation {
          guard
            let answer = await ask(
              implementation, provider: .commandRunner, action: "resolve", phase: .lint, name: nil,
              properties: ["command": command.sent, "context": context],
              useName: "the command runner \(runner.by)", at: line.location)
          else { return }
          guard answer["handle"] == true || (answer["command"] ?? .null) != .null else { continue }
        }
        problems.append(
          Self.laterLineProblem(command, keyword: keyword, by: runner.by, at: line.location))
        break
      }
    }
  }

  /// `describe` in the `lint` phase: its error fails lint, its warnings are shown, and
  /// `unchecked: true` lists the use.
  private mutating func lintDescribe(
    _ node: BoundStatement, keyword: String, command: RunnerCommand, runner: LintRunner,
    implementation: HandlerImplementation, context: JSONValue
  ) async {
    let at = node.syntax.location
    let useName = "\(keyword) (run by \(runner.by))"
    var options: [JSONValue] = []
    var process = keyword == "START" || Self.hearsItsProcess(node)
    for option in node.options {
      if option.declared && Self.processOptions.contains(option.name) { process = true }
      guard !option.declared || Self.runnerGivenOptions.contains(option.name) else { continue }
      var json: [String: JSONValue] = ["name": .string(option.name)]
      if let value = option.value { json["value"] = Self.lintValue(value) }
      options.append(.object(json))
    }
    var properties: [String: JSONValue] = [
      "command": command.sent, "options": .array(options), "context": context,
    ]
    if process {
      properties["process"] =
        keyword == "START"
        ? ["started-by": "START", "as": node.syntax.asName?.literal.map(JSONValue.string) ?? .null]
        : ["started-by": "RUN"]
    }
    guard
      let answer = await ask(
        implementation, provider: .commandRunner, action: "describe", phase: .lint, name: nil,
        properties: properties, useName: useName, at: at)
    else { return }
    for warning in answer["warnings"]?.arrayValue ?? [] {
      warnings.append(
        Problem(
          check: "handler-warning",
          message: "\(useName): \(warning.stringValue ?? warning.jsonText)", location: at))
    }
    if answer["unchecked"] == true {
      unchecked.append(
        UncheckedUse(
          keyword: node.syntax.keyword,
          reason: "its command runner can't check it without planning", location: at))
    }
  }
}
