import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A command runner is asked about a block's whole text, so one that would take a line
// further down never sees it as a command of its own, and the shell would be handed a
// program it doesn't know (docs/wrapp/syntax.md § "A command as a block").
extension Planning {
  /// Checks that no command runner would take a line of a block after its first, for a
  /// block no runner runs itself; false when one would, which is reported.
  mutating func checkLaterLines(
    _ raw: WrappaSyntax.RawCommand, keyword: String
  ) async -> Bool {
    guard let block = raw.block, !visibleRegistrations(.commandRunner).isEmpty else { return true }
    var passes = true
    for line in block.laterLines {
      guard let parts = flow.inLaunch ? launchRawParts(line) : rawParts(line) else { return false }
      let command = Self.launchCommand(line, parts: flow.inLaunch ? parts : Self.tagged(parts))
      guard let taker = await runnerTaking(command, at: line.location) else { continue }
      problems.append(
        Self.laterLineProblem(command, keyword: keyword, by: taker, at: line.location))
      passes = false
    }
    return passes
  }

  static func laterLineProblem(
    _ command: RunnerCommand, keyword: String, by runner: String, at location: SourceLocation
  ) -> Problem {
    Problem(
      check: "runner-on-later-line",
      message: "the command runner \(runner) takes \(command.flat), but it's asked about a "
        + "\(keyword)'s whole command, never a line further down: give this line a RUN of its own",
      location: location)
  }

  /// A build's parts, each value known, as a launch tags them.
  private static func tagged(_ parts: [WrappaExtensionKit.RawCommand.Part])
    -> [WrappaExtensionKit.RawCommand.Part]
  {
    parts.map { part in
      guard case .value(let value, let quoting) = part else { return part }
      return .value(["value": value], quoting: quoting)
    }
  }

  /// The runner that would rewrite a command or run it itself, if one would.
  private mutating func runnerTaking(_ command: RunnerCommand, at location: SourceLocation)
    async -> String?
  {
    let flat = command.flat
    for registration in visibleRegistrations(.commandRunner)
    where !flow.runnersPlanning.contains(registration.seq) {
      if let match = registration.match {
        let range = NSRange(flat.startIndex..., in: flat)
        guard match.firstMatch(in: flat, options: [.anchored], range: range) != nil else {
          continue
        }
      }
      guard let implementation = registration.implementation else { return registration.by }
      guard
        let answer = await ask(
          implementation, provider: .commandRunner, action: "resolve", phase: .plan, name: nil,
          properties: [
            "command": command.sent, "context": .object(runnerContext(registration)),
          ], useName: "the command runner \(registration.by)", at: location)
      else { return nil }
      if answer["handle"] == true { return registration.by }
      if let answered = answer["command"], answered != .null { return registration.by }
    }
    return nil
  }
}
