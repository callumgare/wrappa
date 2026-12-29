import WrappaCoreInstructions
import WrappaExtensionKit

// Declarations, records and the nodes of other body contexts: each keyword's synopsis in
// docs/wrapp/instructions/, as data.

extension Keyword {
  /// `CONST <name> [--kind=<kind>…] = <expression>`.
  static let const = Keyword(
    name: "CONST", contexts: BodyContext.declarations,
    forms: [
      KeywordForm(slots: [.argument("name")] + SlotDeclaration.kindOptions, assignment: .required)
    ],
    declares: true)

  /// `VAR <name> [--kind=<kind>…] [= <expression>]`.
  static let `var` = Keyword(
    name: "VAR", contexts: BodyContext.declarations,
    forms: [
      KeywordForm(slots: [.argument("name")] + SlotDeclaration.kindOptions, assignment: .optional)
    ],
    declares: true)

  /// `SET <name> = <expression>`: a variable, written bare.
  static let set = Keyword(
    name: "SET", contexts: BodyContext.declarations.union([.buildEnd]),
    forms: [KeywordForm(slots: [.argument("name", .handle(.var))], assignment: .required)])

  /// `INPUT <name> [--kind=<kind>…] [--default=<value>]`.
  static let input = Keyword(
    name: "INPUT", contexts: BodyContext.build,
    forms: [
      KeywordForm(
        slots: [.argument("name")] + SlotDeclaration.kindOptions + [.option("default", .any)])
    ],
    declares: true)

  /// `STORE <name> [--retention=…] [--shared-by=…] [--key=<key>] [--exclusive[=<lock>]]`.
  static let store = Keyword(
    name: "STORE", contexts: BodyContext.build,
    forms: [
      KeywordForm(slots: [
        .argument("name"), .option("retention", Schema.text.oneOf(["keep", "cache", "session"])),
        .option("shared-by", Schema.text.oneOf(["app-bundle-id", "key"])), .option("key"),
        .option("exclusive", .any),
      ])
    ],
    declares: true)

  /// `LOCK <name> [--shared-by=app-bundle-id|key] [--key=<key>]`.
  static let lock = Keyword(
    name: "LOCK", contexts: BodyContext.build,
    forms: [
      KeywordForm(slots: [
        .argument("name"), .option("shared-by", Schema.text.oneOf(["app-bundle-id", "key"])),
        .option("key"),
      ])
    ],
    declares: true)

  /// `USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… [AS <name> | DIRECTLY]`:
  /// its other options are the module's params.
  static let use = Keyword(
    name: "USE", contexts: BodyContext.build,
    forms: [
      KeywordForm(
        slots: [.option("checksum", .text(.checksum)), .argument("path")], words: .use,
        named: true, openOptions: true)
    ],
    declares: true)

  /// `SIGNAL <name> ON <watcher>`, or `SIGNAL <name>` opening a block.
  static let signal = Keyword(
    name: "SIGNAL", contexts: BodyContext.declarations,
    forms: [
      KeywordForm(
        opensBody: true, slots: [.argument("name")], matches: { plainWords($0).count == 1 }),
      KeywordForm(slots: [.argument("name")], words: .signalLine, openOptions: true),
    ],
    body: .context(.signal), declares: true)

  /// `LAUNCH <program> [<argument>…]`, or `LAUNCH` alone opening a block.
  static let launch = Keyword(
    name: "LAUNCH", contexts: BodyContext.build,
    forms: [
      KeywordForm(opensBody: true, matches: { $0.isEmpty }),
      KeywordForm(
        rest: .arguments,
        slots: [.argument("program", .text(.anyPath)), .argument("arguments", variadic: true)]),
    ],
    body: .context(.launch))

  /// `PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]`: a node of a signature.
  static let param = Keyword(
    name: "PARAM", contexts: [],
    forms: [
      KeywordForm(
        slots: [.argument("name")] + SlotDeclaration.kindOptions + [
          .option("option", .bool), .option("default", .any),
        ])
    ])

  /// `FIELD <name> [--kind=<kind>…] [--default=<value>]`: a node of a kind or a signal.
  static let field = Keyword(
    name: "FIELD", contexts: [.kind, .signal],
    forms: [
      KeywordForm(
        slots: [.argument("name")] + SlotDeclaration.kindOptions + [.option("default", .any)])
    ])

  /// `RETURN [--kind=<kind>] <handle>`; its other form, `RETURN [--kind=<kind>] <a node
  /// that makes one>`, is read as that node (`Signatures.returnShape`).
  static let returnHandle = Keyword(
    name: "RETURN", contexts: [.handler],
    forms: [KeywordForm(slots: [.option("kind"), .argument("handle")])])

  /// A code instruction's keyword: its slots and where it's used from its signature
  /// (docs/wrapp/blocks-and-scope.md § "Body contexts" - a code instruction's says
  /// `build` and/or `launch`).
  static func code(_ instruction: any WrappaInstruction.Type) -> Keyword {
    let signature = instruction.signature
    var contexts = BodyContext.of(signature.usedIn)
    var form = KeywordForm(
      rest: signature.takesRawCommand ? .raw : .words, slots: signature.slots,
      named: signature.returns != nil)
    switch signature.keyword {
    // docs/wrapp/syntax.md § "A raw command" - only with --detach does its command end at
    // its AS.
    // docs/wrapp/instructions/run.md § "RUN" - an option RUN doesn't have is the runner's.
    case "RUN":
      form.asNamesRawWith = Run.detachOption
      form.openOptions = true
    // docs/wrapp/instructions/edit.md § "EDIT" - its options are an editor's: wrappa's own
    // are declared on it, and the planner checks the rest against the editors registered.
    case "EDIT":
      form.openOptions = true
    // docs/wrapp/instructions/mount.md § "MOUNT" - its options are its type's settings.
    case "MOUNT":
      form.openOptions = true
      contexts.formUnion(BodyContext.withs)
    // docs/wrapp/instructions/trigger.md § "TRIGGER" - its options are its signal's fields,
    // and it's what a build's ON body holds.
    case "TRIGGER":
      form.openOptions = true
      contexts.formUnion([.buildOn, .buildWithOn])
    // docs/wrapp/instructions/stop.md § "STOP" - alone, it's its WITH's statement's.
    case "STOP": contexts.insert(.buildWithOn)
    // docs/wrapp/instructions/on.md § "`ON BUILD END`" - never an APP.
    case "APP": contexts.remove(.buildEnd)
    default: break
    }
    var forms = [form]
    if form.rest == .raw {
      // docs/wrapp/syntax.md § "A command as a block" - with only options and an AS on its
      // line, the command is on the lines below.
      var block = form
      (block.opensBody, block.bodyIsRaw, block.rest) = (true, true, .words)
      block.asNamesRawWith = nil
      let named = form.asNamesRawWith.map { "--" + $0 }
      block.matches = { rest in
        let words = plainWords(rest)
        let isNamed = named.map(rest.contains) ?? false
        return words.isEmpty
          || (isNamed && words.count == 2 && words[0].uppercased() == "AS")
      }
      forms.insert(block, at: 0)
    }
    return Keyword(
      name: signature.keyword, contexts: contexts, forms: forms,
      body: form.rest == .raw ? .with : .none, instruction: instruction)
  }
}
