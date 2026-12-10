import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A one-program `LAUNCH`: docs/wrappfile/instructions.md § "LAUNCH".
extension Planning {
  /// `LAUNCH <program> [<argument>…]`: its first word the program, the rest its
  /// arguments, an option-looking word among them as written
  /// (docs/wrappfile/syntax.md § "Options" - before a LAUNCH's program), each text
  /// (docs/wrappfile/instructions.md § "LAUNCH" - its arguments are text). It's planned at
  /// the build's end: a state is read at its value there, and `${platform.…}` when the
  /// app is opened, so tagged as an expression (docs/execution-model.md § "When a value
  /// is known").
  mutating func planLaunch(_ node: Node) {
    scope.inLaunch = true
    defer { scope.inLaunch = false }
    var words: [JSONValue] = []
    var failed = false
    for item in node.items {
      var texts: [JSONValue]?
      switch item {
      case .word(let word):
        texts = launchArguments(word)
      case .option(let option):
        guard !words.isEmpty || failed else {
          problems.append(
            Problem(
              check: "unknown-option", message: "LAUNCH has no option --\(option.name)",
              location: option.location))
          return
        }
        texts = launchOption(option)
      }
      if let texts { words += texts } else { failed = true }
    }
    guard !failed else { return }
    guard let first = words.first else {
      problems.append(
        Problem(
          check: "wrong-argument-count", message: "LAUNCH needs a program",
          location: node.location))
      return
    }
    // docs/building/planning.md § "Its schema" - one program's path is known when
    // planned: a launch that works its program out is a block.
    guard case .string(let program)? = first["value"] else {
      problems.append(
        Problem(
          check: "known-when-reached",
          message: "LAUNCH's program is worked out when the app is opened here, so it isn't "
            + "known when planned: a launch that works its program out is a LAUNCH block",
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
    launch = PlannedLaunch(
      form: .program(path: path, arguments: Array(words.dropFirst())), at: node.location)
  }

  /// An option among a LAUNCH's arguments, as the word it was written as, tagged.
  mutating func launchOption(_ option: OptionItem) -> [JSONValue]? {
    switch option.value {
    case nil: return [["value": .string("--\(option.name)")]]
    case .word(let word): return launchArguments(word, prefix: "--\(option.name)=")
    case .expression(let expression):
      let prefix = TextPart.text("--\(option.name)=")
      guard let parsed = parsed(expression) else { return nil }
      return launchText([prefix, .value(parsed)]).map { [$0] }
    }
  }
}
