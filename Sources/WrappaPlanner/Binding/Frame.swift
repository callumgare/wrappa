/// The body a node is bound in: its context, and what the blocks around it narrow
/// (docs/wrappfile/blocks-and-scope.md § "Contexts").
struct Frame {
  var context: ContextKind
  /// Whether it's the file's top level itself, outside every block.
  var isFile = false
  /// Whether its body starts with a signature, whose `PARAM`s come first.
  var takesParams = false
  /// For a `REGISTER` block, its extension point (`INSTRUCTION`).
  var point: String?
  /// Whether no node but a `PARAM` has come yet.
  var signatureOpen = true
  /// In a `SIGNAL` block, whether its `ON` has come.
  var watcherSeen = false
  /// Inside an `IF`, a loop or a `TRY`, where no `REGISTER` or `USE` is written.
  var inControl = false
  /// Inside a loop, whose body declares nothing, and which `BREAK` leaves.
  var inLoop = false
  var inLayerHint = false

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
      // docs/wrappfile/blocks-and-scope.md § "Contexts" - a signature is the start of a
      // REGISTER INSTRUCTION, REGISTER COMMAND-RUNNER or SIGNAL block.
      let signature =
        context == .signal
        || (context == .handler && ["INSTRUCTION", "COMMAND-RUNNER"].contains(point ?? ""))
      return Frame(context: context, takesParams: signature, point: point)
    case .on:
      return Frame(context: context.isLaunch ? .launchOn : .buildOn)
    case .none:
      return self
    }
  }

  /// Why a node of a keyword isn't taken here, or nil when it is.
  ///
  /// See:
  /// - docs/wrappfile/blocks-and-scope.md § "Contexts"
  /// - docs/wrappfile/blocks-and-scope.md § "Scope blocks"
  /// - docs/wrappfile/blocks-and-scope.md § "Plain blocks"
  /// - docs/wrappfile/states-and-signals.md § "Declaring a signal"
  func refusal(of keyword: Keyword, givesOption: (String) -> Bool) -> String? {
    switch keyword.name {
    case "PARAM": return paramRefusal(givesOption: givesOption)
    case "FIELD" where context == .signal && !watcherSeen:
      return "a SIGNAL block's FIELDs come after its ON"
    case _ where keyword.words[0] == "ON" && context == .signal:
      if keyword.name == "ON BUILD END" { return "ON BUILD END isn't a watcher" }
      if watcherSeen { return "a SIGNAL block has one ON, naming its watcher" }
      return nil
    default:
      break
    }
    if !keyword.contexts.contains(context) {
      return "\(keyword.name) isn't taken in \(context.rawValue)\(Self.whereTaken(keyword))"
    }
    return narrowing(of: keyword)
  }

  private func paramRefusal(givesOption: (String) -> Bool) -> String? {
    guard takesParams else {
      return
        "a PARAM is written only first in a REGISTER INSTRUCTION, REGISTER COMMAND-RUNNER "
        + "or SIGNAL block, or at a module's top level"
    }
    if !signatureOpen || watcherSeen { return "a PARAM comes before every other node of its block" }
    // docs/cli.md § "What it checks" - a runner's PARAMs are only options.
    if point == "COMMAND-RUNNER" && !givesOption("option") {
      return "a command runner's PARAMs are options: give it --option"
    }
    return nil
  }

  /// What the blocks around a node narrow its context by.
  private func narrowing(of keyword: Keyword) -> String? {
    let words = keyword.words
    if words[0] == "STAGE" && !isFile {
      return "a STAGE is written only at the top level, outside every other block"
    }
    if (words[0] == "REGISTER" || words[0] == "USE") && inControl {
      return "a \(words[0]) is never inside an IF, a FOR, a REPEAT, a WHILE or a TRY"
    }
    if words[0] == "LAYER-HINT" && inLayerHint { return "a LAYER-HINT is never in another" }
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
    let places = ContextKind.allCases.filter(keyword.contexts.contains).map(\.rawValue)
    guard !places.isEmpty else { return "" }
    return ": it's taken in " + places.joined(separator: ", ")
  }
}
