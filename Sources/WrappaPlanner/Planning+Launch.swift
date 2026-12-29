import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A one-program `LAUNCH`: docs/wrapp/instructions/launch.md § "LAUNCH".
extension Planning {
  /// `LAUNCH <program> [<argument>…]`: its first word the program, the rest its
  /// arguments, an option-looking word among them as written
  /// (docs/wrapp/syntax.md § "Options" - before a LAUNCH's program), each text
  /// (docs/wrapp/instructions/launch.md § "LAUNCH" - its arguments are text). It's planned at
  /// the build's end: a variable is read at its value there, and `${platform.…}` when the
  /// app is opened, so tagged as an expression:
  /// docs/execution-model.md § "When a value is known". Every one reached is also checked
  /// where it's written (`when` `.atItsLine`), each variable unknown there, so an error in one
  /// a later `LAUNCH` replaces is still found, at its line. Nil when it's wrong, which
  /// was reported, or when it reads a variable, checked at its line.
  mutating func planLaunch(_ node: Node, when: Scope.OneProgramLaunch) async
    -> PlannedLaunch?
  {
    scope.inLaunch = true
    scope.oneProgramLaunch = when
    defer {
      scope.inLaunch = false
      scope.oneProgramLaunch = nil
    }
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
          return nil
        }
        texts = launchOption(option)
      }
      if let texts { words += texts } else { failed = true }
    }
    guard !failed else { return nil }
    guard let first = words.first else {
      problems.append(
        Problem(
          check: "wrong-argument-count", message: "LAUNCH needs a program",
          location: node.location))
      return nil
    }
    // docs/check-ids.md § "`known-when-reached`" - an argument reads nothing known
    // when reached but `${platform.…}`.
    for word in words.dropFirst() {
      guard let expression = word["expression"],
        let read = Self.reads(in: expression).first(where: { !$0.hasPrefix("platform.") })
      else { continue }
      problems.append(
        Problem(
          check: "known-when-reached",
          message: "LAUNCH's argument reads \(read), known only when the app is opened: a "
            + "one-program LAUNCH's arguments read nothing known when reached but "
            + "${platform.…}; a launch that works it out is a LAUNCH block",
          location: node.location))
      return nil
    }
    // docs/formats/plan.md § "Its schema" - one program's path is known when
    // planned: a launch that works its program out is a block.
    guard case .string(var program)? = first["value"] else {
      problems.append(
        Problem(
          check: "known-when-reached",
          message: "LAUNCH's program is worked out when the app is opened here, so it isn't "
            + "known when planned: a launch that works its program out is a LAUNCH block",
          location: node.location))
      return nil
    }
    // docs/wrapp/paths.md § "Where a path can have a scheme" - its program is a path
    // in the app, which a registered scheme may resolve.
    if mayResolve(program, use: .app) {
      guard let resolved = await resolvedPath(program, use: .app, at: node.location) else {
        return nil
      }
      program = resolved.path
    }
    let path: String
    if program.hasPrefix("/") {
      path = HostPath.normalized(program)
    } else {
      do {
        path = try AppPath.normalize(program)
      } catch {
        problems.append(
          Problem(check: "wrong-kind", message: "\(error)", location: node.location))
        return nil
      }
    }
    return PlannedLaunch(
      form: .program(path: path, arguments: Array(words.dropFirst())), at: node.location)
  }

  /// The names a tagged expression reads, but in a value known when planned.
  static func reads(in expression: JSONValue) -> [String] {
    if let items = expression.arrayValue { return items.flatMap { reads(in: $0) } }
    guard let object = expression.objectValue else { return [] }
    if case .string(let name)? = object["read"] { return [name] }
    // A param's `given` value reads only through `given`: its schema is a kind's.
    if let given = object["given"] { return reads(in: given) }
    if let word = object["word"] { return reads(in: word) }
    return object.filter { $0.key != "value" }.sorted { $0.key < $1.key }
      .flatMap { reads(in: $0.value) }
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
