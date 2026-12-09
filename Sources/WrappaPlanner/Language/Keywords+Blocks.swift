import WrappaExtensionKit
import WrappaSyntax

// Blocks and control: each keyword's synopsis in docs/wrappfile/instructions.md, and
// where it's written, docs/wrappfile/blocks-and-scope.md § "Contexts", as data.

extension Keyword {
  /// Where an instruction is: what a stage holds, a build's end, a launch and its `ON`s.
  static let anywhereSteps: Set<ContextKind> = ContextKind.buildSteps.union(ContextKind.launches)

  /// `STAGE <name> [FROM <stage or path>]`, written only at the top level.
  static let stage = Keyword(
    name: "STAGE", contexts: [.topLevel],
    forms: [
      KeywordForm(
        opensBody: true, slots: [.argument("name"), .argument("from", required: false)],
        words: .stage)
    ],
    body: .context(.stage), milestone: "M2c")

  /// `IF <condition>`, with `ELSE IF <condition>` and `ELSE`.
  static let ifBlock = Keyword(
    name: "IF", contexts: anywhereSteps.union([.buildOn]),
    forms: [
      KeywordForm(
        opensBody: true, rest: .expression,
        closings: [Closing(["ELSE", "IF"], rest: .expression), Closing(["ELSE"])])
    ],
    body: .plain(.ifBlock), milestone: "M2d")

  /// `FOR <name> IN <list>`: anywhere but a build's `ON` body, which holds only `TRIGGER`s.
  static let forLoop = Keyword(
    name: "FOR", contexts: anywhereSteps,
    forms: [
      KeywordForm(
        opensBody: true, rest: .expression, wordsBeforeRest: 2, slots: [.argument("name")],
        words: .forLoop)
    ],
    body: .plain(.forLoop), milestone: "M2d")

  /// `REPEAT` … `UNTIL <condition>`, in a launch only.
  static let repeatLoop = Keyword(
    name: "REPEAT", contexts: ContextKind.launches,
    forms: [
      KeywordForm(
        opensBody: true,
        closings: [Closing(["UNTIL"], rest: .expression, opensBranch: false)],
        closedByEnd: false)
    ],
    body: .plain(.repeatLoop), milestone: "M2d")

  /// `WHILE <condition>`, in a launch only.
  static let whileLoop = Keyword(
    name: "WHILE", contexts: ContextKind.launches,
    forms: [KeywordForm(opensBody: true, rest: .expression)],
    body: .plain(.whileLoop), milestone: "M2d")

  /// `TRY` … `ELSE` …, in a launch only.
  static let tryBlock = Keyword(
    name: "TRY", contexts: ContextKind.launches,
    forms: [KeywordForm(opensBody: true, closings: [Closing(["ELSE"])])],
    body: .plain(.tryBlock), milestone: "M2d")

  /// `BREAK`, in a launch's loop only.
  static let breakLoop = Keyword(
    name: "BREAK", contexts: ContextKind.launches, forms: [KeywordForm()], milestone: "M2d")

  /// `LAYER-HINT`, never in an `ON`'s body, a launch or another `LAYER-HINT`.
  static let layerHint = Keyword(
    name: "LAYER-HINT", contexts: ContextKind.build, forms: [KeywordForm(opensBody: true)],
    body: .plain(.layerHint), milestone: "M2d")

  /// Where an `ON` is written: never in an `ON`'s body or a build's end; in a `SIGNAL`
  /// block, its one line names the signal's watcher.
  static let onContexts = ContextKind.build.union([.launch, .signal])

  /// `ON SIGNAL <signal> [--when=<condition>] [--latest]`.
  static let onSignal = Keyword(
    name: "ON SIGNAL", contexts: onContexts,
    forms: [onForm([.argument("signal", .handle(.signal))])], body: .on, milestone: "M3")

  /// `ON STATE CHANGE <state> [--when=<condition>] [--latest]`.
  static let onStateChange = Keyword(
    name: "ON STATE CHANGE", contexts: onContexts,
    forms: [onForm([.argument("state", .handle(.state))])], body: .on, milestone: "M3")

  /// `ON CONDITION <expression>`.
  static let onCondition = Keyword(
    name: "ON CONDITION", contexts: onContexts,
    forms: [KeywordForm(opensBody: true, rest: .expression)], body: .on, milestone: "M3")

  /// `ON MANUAL TRIGGER`: the watcher of a signal only `TRIGGER` triggers.
  static let onManualTrigger = Keyword(
    name: "ON MANUAL TRIGGER", contexts: onContexts, forms: [onForm([])], body: .on,
    milestone: "M3")

  /// `ON BUILD END`: steps at the build's end, in a build only.
  static let onBuildEnd = Keyword(
    name: "ON BUILD END", contexts: ContextKind.build, forms: [KeywordForm(opensBody: true)],
    body: .context(.buildEnd), milestone: "M3")

  /// `ON <watcher> [--when=<condition>] [--latest]`: a watcher written in place, its words
  /// its watchable's to check (M3).
  static let onWatcher = Keyword(
    name: "ON", contexts: onContexts,
    forms: [KeywordForm(opensBody: true, words: .unchecked, openOptions: true)], body: .on,
    milestone: "M3")

  private static func onForm(_ slots: [SlotDeclaration]) -> KeywordForm {
    KeywordForm(
      opensBody: true, slots: slots + [.option("when"), .option("latest", .bool)])
  }
}
