import WrappaExtensionKit
import WrappaSyntax

// Blocks and control: each keyword's synopsis in docs/wrapp/instructions/, and
// where it's written, docs/wrapp/blocks-and-scope.md § "Body contexts", as data.

extension Keyword {
  /// Where an instruction is: what a stage holds, a build's end, a launch and its `ON`s.
  static let anywhereSteps: Set<BodyContext> = BodyContext.buildSteps.union(BodyContext.launches)

  /// `STAGE <name> [FROM <stage or path>]`, written only at the top level.
  static let stage = Keyword(
    name: "STAGE", contexts: [.topLevel],
    forms: [
      KeywordForm(
        opensBody: true, slots: [.argument("name"), .argument("from", required: false)],
        words: .stage)
    ],
    body: .context(.stage))

  /// `FROM <stage or path>`: the top level's own base, once, above its first step
  /// (docs/wrapp/instructions/from.md § "FROM").
  static let from = Keyword(
    name: "FROM", contexts: [.topLevel], forms: [KeywordForm(slots: [.argument("from")])])

  /// `IF <condition>`, with `ELSE IF <condition>` and `ELSE`.
  static let ifBlock = Keyword(
    name: "IF", contexts: anywhereSteps.union([.buildOn, .buildWithOn]),
    forms: [
      KeywordForm(
        opensBody: true, rest: .expression,
        closings: [Closing(["ELSE", "IF"], rest: .expression), Closing(["ELSE"])])
    ],
    body: .plain(.ifBlock))

  /// `FOR <name> IN <list>`: anywhere but a build's `ON` body, which holds only `TRIGGER`s.
  static let forLoop = Keyword(
    name: "FOR", contexts: anywhereSteps,
    forms: [
      KeywordForm(
        opensBody: true, rest: .expression, wordsBeforeRest: 2, slots: [.argument("name")],
        words: .forLoop)
    ],
    body: .plain(.forLoop))

  /// `REPEAT` … `UNTIL <condition>`, in a launch only.
  static let repeatLoop = Keyword(
    name: "REPEAT", contexts: BodyContext.launches,
    forms: [
      KeywordForm(
        opensBody: true,
        closings: [Closing(["UNTIL"], rest: .expression, opensBranch: false)],
        closedByEnd: false)
    ],
    body: .plain(.repeatLoop))

  /// `WHILE <condition>`, in a launch only.
  static let whileLoop = Keyword(
    name: "WHILE", contexts: BodyContext.launches,
    forms: [KeywordForm(opensBody: true, rest: .expression)],
    body: .plain(.whileLoop))

  /// `TRY` … `ELSE` …, in a launch only.
  static let tryBlock = Keyword(
    name: "TRY", contexts: BodyContext.launches,
    forms: [KeywordForm(opensBody: true, closings: [Closing(["ELSE"])])],
    body: .plain(.tryBlock))

  /// `BREAK`, in a launch's loop only.
  static let breakLoop = Keyword(
    name: "BREAK", contexts: BodyContext.launches, forms: [KeywordForm()])

  /// `LAYER-HINT`, never in an `ON`'s body, a launch or another `LAYER-HINT`.
  static let layerHint = Keyword(
    name: "LAYER-HINT", contexts: BodyContext.build, forms: [KeywordForm(opensBody: true)],
    body: .plain(.layerHint))

  /// Where an `ON` is written: never in an `ON`'s body or a build's end; in a `SIGNAL`
  /// block, its one line names the signal's watcher; in a `WITH`, it lasts as long as the
  /// `WITH`'s statement.
  static let onContexts = BodyContext.build.union([.launch, .signal]).union(BodyContext.withs)

  /// `ON SIGNAL <signal> [--when=<condition>] [--latest]`.
  static let onSignal = Keyword(
    name: "ON SIGNAL", contexts: onContexts,
    forms: [onForm([.argument("signal", .handle(.signal))])], body: .on)

  /// `ON VAR CHANGE <variable> [--when=<condition>] [--latest]`.
  static let onVarChange = Keyword(
    name: "ON VAR CHANGE", contexts: onContexts,
    forms: [onForm([.argument("variable", .handle(.var))])], body: .on)

  /// `ON CONDITION <expression>`.
  static let onCondition = Keyword(
    name: "ON CONDITION", contexts: onContexts,
    forms: [KeywordForm(opensBody: true, rest: .expression, takesThen: true)], body: .on)

  /// `ON MANUAL TRIGGER`: the watcher of a signal only `TRIGGER` triggers.
  static let onManualTrigger = Keyword(
    name: "ON MANUAL TRIGGER", contexts: onContexts, forms: [onForm([])], body: .on)

  /// `ON BUILD END`: steps at the build's end, in a build only.
  static let onBuildEnd = Keyword(
    name: "ON BUILD END", contexts: BodyContext.build,
    forms: [KeywordForm(opensBody: true, takesThen: true)], body: .context(.buildEnd))

  /// `ON <watcher> [--when=<condition>] [--latest]`: a watcher written in place, its words
  /// its watchable's to check.
  static let onWatcher = Keyword(
    name: "ON", contexts: onContexts,
    forms: [KeywordForm(opensBody: true, takesThen: true, words: .unchecked, openOptions: true)],
    body: .on)

  /// `FAIL ["<why>"]`: ends the process of the statement whose `WITH` the `ON` is in, and
  /// fails it (docs/wrapp/instructions/fail.md § "FAIL").
  static let fail = Keyword(
    name: "FAIL", contexts: BodyContext.withOns,
    forms: [KeywordForm(slots: [.argument("reason", required: false)])])

  /// `READY`: lets what follows the `RUN --detach` whose `WITH` the `ON` is in go on
  /// (docs/wrapp/instructions/ready.md § "READY").
  static let ready = Keyword(
    name: "READY", contexts: BodyContext.withOns, forms: [KeywordForm()])

  /// `STOP` alone, in a `WITH`'s `ON`: ends the statement's own process, which succeeds
  /// (docs/wrapp/instructions/stop.md § "STOP").
  static let stopOwn = KeywordForm()

  private static func onForm(_ slots: [SlotDeclaration]) -> KeywordForm {
    KeywordForm(
      opensBody: true, takesThen: true, slots: slots + [.option("when"), .option("latest", .bool)])
  }
}
