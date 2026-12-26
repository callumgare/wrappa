import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// The body a node is bound in: its body context, and what the blocks around it narrow
/// (docs/wrapp/blocks-and-scope.md § "Body contexts").
struct Frame {
  var context: BodyContext
  /// Whether it's the file's top level itself, outside every block.
  var isFile = false
  /// Whether its body starts with a signature, whose `PARAM`s come first.
  var takesParams = false
  /// For a `REGISTER` block, its extension point (`INSTRUCTION`).
  var point: String?
  /// Whether no node but a `PARAM` has come yet.
  var signatureOpen = true
  /// In a `SIGNAL` block, whether a `PARAM` has come.
  var paramsSeen = false
  /// In a `SIGNAL` block, whether its `ON` has come.
  var watcherSeen = false
  /// Inside an `IF`, a loop or a `TRY`, where no `REGISTER` or `USE` is written.
  var inControl = false
  /// Inside a loop, whose body declares nothing, and which `BREAK` leaves.
  var inLoop = false
  var inLayerHint = false
  /// In a `WITH`, or the body of one of its `ON`s, the instruction whose use it's of.
  var withOf: String?

  static let file = Frame(context: .topLevel, isFile: true, takesParams: true)

  /// The frame of the body a node of a keyword opens.
  func child(_ body: BodyRule, point: String?) -> Frame {
    switch body {
    case .plain(let block):
      var frame = self
      frame.isFile = false
      frame.takesParams = false
      frame.signatureOpen = false
      frame.inControl = inControl || block.isControl
      frame.inLoop = inLoop || block.isLoop
      frame.inLayerHint = inLayerHint || block == .layerHint
      return frame
    case .context(let context):
      // docs/wrapp/blocks-and-scope.md § "Body contexts" - a signature is the start of a
      // REGISTER INSTRUCTION, REGISTER COMMAND-RUNNER or SIGNAL block.
      let signature =
        context == .signal
        || (context == .handler && ["INSTRUCTION", "COMMAND-RUNNER"].contains(point ?? ""))
      return Frame(context: context, takesParams: signature, point: point)
    case .on:
      return Frame(context: context.on, withOf: context.on.takesCommands ? withOf : nil)
    case .with:
      return Frame(context: context.isLaunch ? .launchWith : .buildWith)
    case .none:
      return self
    }
  }

  /// Why a node of a keyword isn't taken here, or nil when it is.
  ///
  /// See:
  /// - docs/wrapp/blocks-and-scope.md § "Body contexts"
  /// - docs/wrapp/blocks-and-scope.md § "Scope blocks"
  /// - docs/wrapp/blocks-and-scope.md § "Plain blocks"
  /// - docs/wrapp/instructions/signal.md § "SIGNAL"
  func refusal(of keyword: Keyword, _ node: Node) -> String? {
    switch keyword.name {
    case "PARAM": return paramRefusal(ParamLine(node)).map { $0.message }
    case "FIELD" where context == .signal && !watcherSeen:
      return "a SIGNAL block's FIELDs come after its ON"
    case _ where keyword.words[0] == "ON" && context == .signal:
      if keyword.name == "ON BUILD END" { return "ON BUILD END isn't a watcher" }
      if watcherSeen { return "a SIGNAL block has one ON, naming its watcher" }
      return nil
    default:
      break
    }
    if let refusal = withRefusal(of: keyword, node) { return refusal }
    if !takes(keyword) {
      return "\(keyword.name) isn't taken in \(context.rawValue)\(Self.whereTaken(keyword))"
    }
    return narrowing(of: keyword)
  }

  /// Why a node isn't taken in a `WITH`, or in the body of one of its `ON`s, for what the
  /// `WITH`'s own statement decides.
  ///
  /// docs/wrapp/syntax.md § "`WITH`: what's attached to a statement"
  private func withRefusal(of keyword: Keyword, _ node: Node) -> String? {
    guard let withOf else { return nil }
    switch keyword.name {
    case "MOUNT" where BodyContext.withs.contains(context) && withOf != "RUN":
      return "a \(withOf)'s WITH takes no MOUNT, as only a RUN's mounts last as long as it does: "
        + "write the MOUNT on a line of its own above the \(withOf)"
    case "READY" where withOf != "START":
      return "READY lets what follows a START go on, and this WITH is a \(withOf)'s"
    case "STOP" where context == .buildWithOn && node.firstPlainWord != nil:
      return "in a build, an ON in a WITH acts only on its own statement: STOP alone ends the "
        + "\(withOf)'s process"
    case "ON MANUAL TRIGGER" where BodyContext.withs.contains(context):
      return "MANUAL TRIGGER is a SIGNAL block's watcher"
    case "ON STATE CHANGE", "ON CONDITION":
      guard context == .buildWith else { return nil }
      return "\(keyword.name) hears nothing in a build's WITH: no state changes while a step runs"
    default: return nil
    }
  }

  /// Whether this context takes a keyword, whatever the blocks around narrow it by.
  func takes(_ keyword: Keyword) -> Bool {
    keyword.isTaken(in: context, instructionBody: context == .handler && point == "INSTRUCTION")
  }

  /// Why a `PARAM` isn't taken here, with its check: a runner's named like one of `RUN`'s
  /// or `START`'s own options is `reserved-option`, any other `wrong-context`.
  func paramRefusal(_ param: ParamLine) -> (check: String, message: String)? {
    guard let message = paramRefusalMessage(param) else { return nil }
    if point == "COMMAND-RUNNER", param.options.keys.contains("option"), let name = param.name,
      Self.runAndStartOptions.contains(name)
    {
      return ("reserved-option", message)
    }
    return ("wrong-context", message)
  }

  private func paramRefusalMessage(_ param: ParamLine) -> String? {
    guard takesParams else {
      return
        "a PARAM is written only first in a REGISTER INSTRUCTION, REGISTER COMMAND-RUNNER "
        + "or SIGNAL block, or at a module's top level"
    }
    if !signatureOpen || watcherSeen {
      return "a PARAM comes before every other statement of its block"
    }
    // docs/extensions/extension-points.md § "Its options" - a runner's PARAMs are only options,
    // and none RUN or START has.
    // docs/modules/overview.md § "Its params" - a module's are of no handle's kind, and none is
    // named checksum, format, help or allow-path.
    if point == "COMMAND-RUNNER" {
      if !param.options.keys.contains("option") {
        return "a command runner's PARAMs are options: give it --option"
      }
      if let name = param.name, Self.runAndStartOptions.contains(name) {
        return "a command runner's PARAM can't be named \(name), an option RUN or START has"
      }
    }
    if isFile {
      if let name = param.name, ["checksum", "format", "help", "allow-path"].contains(name) {
        return "a module's PARAM can't be named \(name), which USE or wrappa module takes"
      }
      if let kind = param.options["kind"].flatMap({ $0 }), Schema.HandleKind(rawValue: kind) != nil
      {
        return "a module's PARAM is a value, never a handle's kind (\(kind))"
      }
    }
    return nil
  }

  /// The options `RUN` and `START` have, which a runner's `PARAM`s can't share.
  static let runAndStartOptions: Set<String> = Set(
    (Run.signature.options + Start.signature.options).map { $0.name })

  /// What the blocks around a node narrow its context by.
  private func narrowing(of keyword: Keyword) -> String? {
    let words = keyword.words
    if words[0] == "STAGE" && !isFile {
      return "a STAGE is written only at the top level, outside every other block"
    }
    // docs/wrapp/instructions/from.md § "FROM" - the top level's own, outside every block.
    if keyword.name == "FROM" && keyword.contexts == Keyword.from.contexts && !isFile {
      return "a FROM is written only at the top level, outside every block: a stage gives "
        + "its base in its STAGE line"
    }
    if (words[0] == "REGISTER" || words[0] == "USE") && inControl {
      return "a \(words[0]) is never inside an IF, a FOR, a REPEAT, a WHILE or a TRY"
    }
    if words[0] == "LAYER-HINT" && inLayerHint { return "a LAYER-HINT is never in another" }
    if keyword.name == "REGISTER TOOL" && !isFile {
      return "a REGISTER TOOL is written only at a file's top level, outside every block"
    }
    if words[0] == "BREAK" && !inLoop {
      return "BREAK leaves the loop around it, a FOR, REPEAT or WHILE, and there's none"
    }
    if keyword.declares && inLoop {
      return "a loop's body declares nothing, as it would be declared again on each pass"
    }
    if words[0] == "RETURN" && point != "INSTRUCTION" {
      return "a RETURN is written only in a REGISTER INSTRUCTION block"
    }
    return nil
  }

  /// Where a keyword is taken, for a message.
  private static func whereTaken(_ keyword: Keyword) -> String {
    let isOn = keyword.words[0] == "ON"
    let places = BodyContext.allCases.filter {
      keyword.contexts.contains($0) && !(isOn && $0 == .signal)
        // A WITH's ON takes what any ON does.
        && !($0 == .launchWithOn && keyword.contexts.contains(.launchOn))
        && !($0 == .buildWithOn && keyword.contexts.contains(.buildOn))
    }
    .map(\.rawValue)
    guard !places.isEmpty else { return "" }
    // An ON in a SIGNAL block is only its one watcher line.
    let watcher =
      isOn && keyword.contexts.contains(.signal) ? ", and as a SIGNAL block's watcher line" : ""
    return ": it's taken in " + places.joined(separator: ", ") + watcher
  }
}

/// A `PARAM` line's name and options, as written.
struct ParamLine {
  var name: String?
  var options: [String: String?] = [:]

  init(_ node: Node) {
    for item in node.items {
      switch item {
      case .word(let word): name = name ?? word.literal
      case .option(let option):
        if case .word(let word)? = option.value {
          options[option.name] = word.literal
        } else {
          options[option.name] = .some(nil)
        }
      }
    }
  }
}
