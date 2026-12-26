import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A command as command runners are asked about it: text, and, in a launch, each value
/// known only when reached, by its source text (`${state.exe}`) and its part as planned
/// (docs/extensions/protocol/actions.md § "Running a command").
struct RunnerCommand: Equatable {
  enum Piece: Equatable {
    case text(String)
    case unknown(String, WrappaExtensionKit.RawCommand.Part)
  }

  private(set) var pieces: [Piece] = []
  /// Whether it's written as a block, which a rewrite of it still is
  /// (docs/wrapp/syntax.md § "A command as a block").
  var isBlock = false

  init(_ pieces: [Piece], isBlock: Bool = false) {
    self.isBlock = isBlock
    for piece in pieces { append(piece) }
  }

  private mutating func append(_ piece: Piece) {
    if case .text(let text) = piece {
      if text.isEmpty { return }
      if case .text(let before)? = pieces.last {
        pieces[pieces.count - 1] = .text(before + text)
        return
      }
    }
    pieces.append(piece)
  }

  /// The command as text, each unknown as written: what `--match` is matched against.
  var flat: String {
    pieces.map { piece in
      switch piece {
      case .text(let text): text
      case .unknown(let source, _): source
      }
    }.joined()
  }

  var hasUnknowns: Bool {
    pieces.contains { if case .unknown = $0 { true } else { false } }
  }

  /// As sent: text, or, holding an unknown, a list of its parts.
  var sent: JSONValue {
    guard hasUnknowns else { return .string(flat) }
    return .array(
      pieces.map { piece in
        switch piece {
        case .text(let text): .string(text)
        case .unknown(let source, _): ["unknown": .string(source)]
        }
      })
  }

  /// As the plan keeps a raw command.
  var json: JSONValue { WrappaExtensionKit.RawCommand(parts: parts, isBlock: isBlock).json }

  var parts: [WrappaExtensionKit.RawCommand.Part] {
    pieces.map { piece in
      switch piece {
      case .text(let text): .text(text)
      case .unknown(_, let part): part
      }
    }
  }

  /// The source text of each unknown in a span of `flat`, by characters.
  func unknowns(in span: Range<Int>) -> [String] {
    var offset = 0
    var found: [String] = []
    for piece in pieces {
      let length: Int
      switch piece {
      case .text(let text): length = text.count
      case .unknown(let source, _):
        length = source.count
        if offset < span.upperBound && offset + length > span.lowerBound { found.append(source) }
      }
      offset += length
    }
    return found
  }

  /// What follows the first `count` characters of `flat`, which end in text.
  func dropping(_ count: Int) -> RunnerCommand {
    var left = count
    var kept: [Piece] = []
    for piece in pieces {
      if left <= 0 {
        kept.append(piece)
        continue
      }
      switch piece {
      case .text(let text):
        if text.count <= left {
          left -= text.count
        } else {
          kept.append(.text(String(text.dropFirst(left))))
          left = 0
        }
      case .unknown(let source, _):
        left -= source.count
      }
    }
    return RunnerCommand(kept)
  }

  /// A runner's answer read back: text, or a list of text and unknowns it was given.
  func reading(_ answer: JSONValue) -> RunnerCommand? {
    if let text = answer.stringValue { return RunnerCommand([.text(text)]) }
    guard let items = answer.arrayValue else { return nil }
    var read: [Piece] = []
    for item in items {
      if let text = item.stringValue {
        read.append(.text(text))
        continue
      }
      guard let source = item["unknown"]?.stringValue, item.objectValue?.count == 1,
        let given = pieces.first(where: {
          if case .unknown(source, _) = $0 { true } else { false }
        })
      else { return nil }
      read.append(given)
    }
    return RunnerCommand(read)
  }

  /// Its value in a launch, as `${handler.…}` gives it: text, or one known when reached.
  var evaluated: Evaluated {
    guard hasUnknowns else { return .value(.string(flat)) }
    return .reached([
      "text": .array(
        pieces.map { piece in
          switch piece {
          case .text(let text): .string(text)
          case .unknown(_, let part):
            if case .value(let tagged, _) = part { tagged["expression"] ?? tagged } else { .null }
          }
        })
    ])
  }
}

/// What the runners made of a `RUN`'s or `START`'s command: the command that runs, the
/// runners that rewrote it, in order, and the one that runs it itself, if one does.
struct RunnerResolution {
  var command: RunnerCommand
  var rewrittenBy: [String] = []
  var handler: Registration?
  /// What its `--match` matched, for a block's `${handler.rest}`.
  var matched = 0
}

/// A command runner's part in a `RUN` or `START`: its rewrites, and, for one that runs the
/// command itself, its steps.
struct RunnerOutcome {
  var rewrittenBy: [String] = []
  var command: RunnerCommand
  var handling: PlannedHandling?
}

// Command runners, asked about each `RUN`'s and `START`'s command while planning:
// - docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER"
// - docs/extensions/protocol/actions.md § "Running a command"
extension Planning {
  /// The `RUN` and `START` options a runner's `describe` is given, beside its own: the
  /// rest are wrappa's alone (docs/extensions/protocol/actions.md § "Running a command").
  static let runnerGivenOptions: Set<String> = ["uses", "network", "mount"]
  /// The options that make a `RUN`'s command a process its runner runs.
  static let processOptions: Set<String> = ["monitor-process", "fail-when", "done-when"]

  /// The command a build's `RUN` or `START` runs, as asked about: text, every value known.
  static func buildCommand(_ argument: JSONValue) -> RunnerCommand? {
    guard let raw = WrappaExtensionKit.RawCommand(json: argument),
      let text = try? raw.shellText()
    else { return nil }
    return RunnerCommand([.text(text)], isBlock: raw.isBlock)
  }

  /// A launch's command: each value known when planned written into its text as the
  /// shell gets it, each known only when reached kept as written.
  static func launchCommand(
    _ raw: WrappaSyntax.RawCommand, parts: [WrappaExtensionKit.RawCommand.Part]
  ) -> RunnerCommand {
    var pieces: [RunnerCommand.Piece] = []
    for (index, part) in parts.enumerated() {
      switch part {
      case .text(let text): pieces.append(.text(text))
      case .value(let tagged, let quoting):
        if let known = tagged["value"],
          let text = try? WrappaExtensionKit.RawCommand(parts: [.value(known, quoting: quoting)])
            .shellText()
        {
          pieces.append(.text(text))
          continue
        }
        var source = "${…}"
        if raw.parts.indices.contains(index), case .value(let expression, _) = raw.parts[index] {
          source = "${\(expression.text)}"
        }
        pieces.append(.unknown(source, part))
      }
    }
    return RunnerCommand(pieces, isBlock: raw.block != nil)
  }

  /// Asks the runners about a command, newest first, until one runs it itself or none
  /// takes it; a rewrite is asked about again from the newest. Nil when that fails, which
  /// is reported (docs/extensions/extension-points.md § "REGISTER COMMAND-RUNNER").
  mutating func resolveCommand(
    _ command: RunnerCommand, keyword: String, at location: SourceLocation
  ) async -> RunnerResolution? {
    var resolution = RunnerResolution(command: command)
    var chain = [command.flat]
    rewriting: while true {
      let current = resolution.command
      for registration in visibleRegistrations(.commandRunner) {
        var matched = 0
        if let match = registration.match {
          let flat = current.flat
          let range = NSRange(flat.startIndex..., in: flat)
          guard let found = match.firstMatch(in: flat, options: [.anchored], range: range),
            let span = Range(found.range, in: flat)
          else { continue }
          matched = flat.distance(from: flat.startIndex, to: span.upperBound)
          // A runner matching a value only the launch knows can't say what it matches.
          if registration.implementation == nil,
            let unknown = current.unknowns(in: 0..<max(matched, 1)).first
          {
            problems.append(
              Problem(
                check: "known-when-reached",
                message: "\(keyword) \(flat): the command runner \(registration.by)'s --match "
                  + "(\(match.pattern)) matches \(unknown), which is known only when the launch "
                  + "reaches it, so what it matches isn't known when the app is built",
                location: location))
            return nil
          }
          if let to = registration.to {
            let replaced = Self.replacing(to, found: found, in: flat)
            let next = RunnerCommand([.text(replaced)] + current.dropping(matched).pieces)
            guard rewrote(&resolution, to: next, by: registration, chain: &chain, at: location)
            else { return nil }
            continue rewriting
          }
        }
        guard let implementation = registration.implementation else {
          resolution.handler = registration
          resolution.matched = matched
          return resolution
        }
        // docs/building/what-builds-keep.md § "Layers" - what a program answered is keyed on
        // the program, so a step it rewrote runs again when it changes.
        let sha256 = Self.programHex(implementation)
        if !flow.resolvedBy.contains(sha256) { flow.resolvedBy.append(sha256) }
        guard
          let answer = await ask(
            implementation, provider: .commandRunner, action: "resolve",
            phase: .plan, name: nil,
            properties: [
              "command": current.sent, "context": .object(runnerContext(registration)),
            ], useName: "the command runner \(registration.by)", at: location)
        else { return nil }
        if answer["handle"] == true {
          resolution.handler = registration
          resolution.matched = matched
          return resolution
        }
        guard let answered = answer["command"], answered != .null else { continue }
        guard let next = current.reading(answered), !next.flat.isEmpty else {
          problems.append(
            Problem(
              check: "refused",
              message: "the command runner \(registration.by) answered \(current.flat) with a "
                + "command that's neither text nor a list of text and the unknowns it was "
                + "given: \(answered.jsonText)", location: location))
          return nil
        }
        guard rewrote(&resolution, to: next, by: registration, chain: &chain, at: location)
        else { return nil }
        continue rewriting
      }
      return resolution
    }
  }

  /// A rewrite recorded: false when it comes back to a command already seen, or goes on
  /// past the limit, which is reported as a cycle naming the chain.
  private mutating func rewrote(
    _ resolution: inout RunnerResolution, to next: RunnerCommand, by registration: Registration,
    chain: inout [String], at location: SourceLocation
  ) -> Bool {
    resolution.rewrittenBy.append(registration.by)
    if chain.contains(next.flat) {
      problems.append(
        Problem(
          check: "handler-cycle",
          message: "the command runners' rewrites come back to a command already seen: "
            + (chain + [next.flat]).joined(separator: " › "), location: location))
      return false
    }
    guard chain.count < Self.resolvingLimit else {
      problems.append(
        Problem(
          check: "handler-cycle",
          message: "the command runners rewrite \(chain[0]) more than \(Self.resolvingLimit) "
            + "times without ending: "
            + (chain.prefix(3) + ["…", next.flat]).joined(separator: " › "),
          location: location))
      return false
    }
    chain.append(next.flat)
    let isBlock = resolution.command.isBlock
    resolution.command = next
    resolution.command.isBlock = isBlock
    return true
  }

  /// `--to` with `$1`…`$9` replaced by what `--match` captured.
  static func replacing(_ to: String, found: NSTextCheckingResult, in text: String) -> String {
    var replaced = ""
    var previous: Character?
    for character in to {
      if previous == "$", let digit = character.wholeNumberValue {
        replaced.removeLast()
        if digit < found.numberOfRanges, let group = Range(found.range(at: digit), in: text) {
          replaced += text[group]
        }
      } else {
        replaced.append(character)
      }
      previous = character
    }
    return replaced
  }

  /// What a runner's `resolve` and `describe` may depend on: where it's used, and, in a
  /// build, the platform, the states and what's alive, each process saying whether this
  /// runner runs it (docs/extensions/protocol/actions.md § "The actions").
  func runnerContext(_ registration: Registration) -> [String: JSONValue] {
    var context: [String: JSONValue] = [
      "used-in": flow.inLaunch ? "launch" : "build",
      "stage": flow.inLaunch ? .null : stage.map { .string(graph.stages[$0]!.display) } ?? .null,
      "folder": .string(Self.folderText(folder)),
    ]
    if !flow.inLaunch {
      context["platform"] = [
        "arch": .string(request.mac.arch), "macos": .string(request.mac.macos),
      ]
      context["states"] = .object(codeStates(file: registration.file))
      context["alive"] = .array(codeAlive("", runner: registration.by))
    } else if program.files.indices.contains(registration.file),
      program.files[registration.file].isModule
    {
      // A module's own states are known when its launch use is planned
      // (docs/extensions/protocol/actions.md § "The actions" - the exceptions).
      context["states"] = .object(codeStates(file: registration.file))
    }
    return context
  }
}
