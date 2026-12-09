import WrappaCoreInstructions
import WrappaExtensionKit

// Declarations, records and the nodes of other contexts: each keyword's synopsis in
// docs/wrappfile/instructions.md, as data.

extension Keyword {
  /// `CONST <name> [--kind=<kind>…] = <expression>`.
  static let const = Keyword(
    name: "CONST", contexts: ContextKind.declarations,
    forms: [
      KeywordForm(slots: [.argument("name")] + SlotDeclaration.kindOptions, assignment: .required)
    ],
    declares: true, milestone: "M2b")

  /// `STATE <name> [--kind=<kind>…] [= <expression>]`.
  static let state = Keyword(
    name: "STATE", contexts: ContextKind.declarations,
    forms: [
      KeywordForm(slots: [.argument("name")] + SlotDeclaration.kindOptions, assignment: .optional)
    ],
    declares: true, milestone: "M2b")

  /// `SET <name> = <expression>`: a state, written bare.
  static let set = Keyword(
    name: "SET", contexts: ContextKind.declarations.union([.buildEnd]),
    forms: [KeywordForm(slots: [.argument("name", .handle(.state))], assignment: .required)],
    milestone: "M2b")

  /// `INPUT <name> [--kind=<kind>…] [--default=<value>]`.
  static let input = Keyword(
    name: "INPUT", contexts: ContextKind.build,
    forms: [
      KeywordForm(
        slots: [.argument("name")] + SlotDeclaration.kindOptions + [.option("default", .any)])
    ],
    declares: true, milestone: "M2b")

  /// `STORE <name> [--retention=…] [--shared-by=…] [--key=<key>] [--exclusive[=<lock>]]`.
  static let store = Keyword(
    name: "STORE", contexts: ContextKind.build,
    forms: [
      KeywordForm(slots: [
        .argument("name"), .option("retention", Schema.text.oneOf(["keep", "cache", "session"])),
        .option("shared-by", Schema.text.oneOf(["app-bundle-id", "key"])), .option("key"),
        .option("exclusive", .any),
      ])
    ],
    declares: true, milestone: "M3")

  /// `LOCK <name> [--shared-by=app-bundle-id|key] [--key=<key>]`.
  static let lock = Keyword(
    name: "LOCK", contexts: ContextKind.build,
    forms: [
      KeywordForm(slots: [
        .argument("name"), .option("shared-by", Schema.text.oneOf(["app-bundle-id", "key"])),
        .option("key"),
      ])
    ],
    declares: true, milestone: "M3")

  /// `USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… [AS <name> | DIRECTLY]`:
  /// its other options are the module's params.
  static let use = Keyword(
    name: "USE", contexts: ContextKind.build,
    forms: [
      KeywordForm(
        slots: [.option("checksum", .text(.checksum)), .argument("path")], words: .use,
        named: true, openOptions: true)
    ],
    declares: true, milestone: "M2c")

  /// `SIGNAL <name> ON <watcher>`, or `SIGNAL <name>` opening a block.
  static let signal = Keyword(
    name: "SIGNAL", contexts: ContextKind.declarations,
    forms: [
      KeywordForm(
        opensBody: true, slots: [.argument("name")], matches: { plainWords($0).count == 1 }),
      KeywordForm(slots: [.argument("name")], words: .signalLine, openOptions: true),
    ],
    body: .context(.signal), declares: true, milestone: "M3")

  /// `LAUNCH <program> [<argument>…]`, or `LAUNCH` alone opening a block.
  static let launch = Keyword(
    name: "LAUNCH", contexts: ContextKind.build,
    forms: [
      KeywordForm(opensBody: true, matches: { $0.isEmpty }),
      KeywordForm(
        rest: .arguments,
        slots: [.argument("program", .text(.anyPath)), .argument("arguments", variadic: true)]),
    ],
    body: .context(.launch), milestone: "M2d")

  /// `PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]`: a node of a signature.
  static let param = Keyword(
    name: "PARAM", contexts: [],
    forms: [
      KeywordForm(
        slots: [.argument("name")] + SlotDeclaration.kindOptions + [
          .option("option", .bool), .option("default", .any),
        ])
    ],
    milestone: "M2d")

  /// `FIELD <name> [--kind=<kind>…] [--default=<value>]`: a node of a kind or a signal.
  static let field = Keyword(
    name: "FIELD", contexts: [.kind, .signal],
    forms: [
      KeywordForm(
        slots: [.argument("name")] + SlotDeclaration.kindOptions + [.option("default", .any)])
    ],
    milestone: "M3")

  /// `RETURN [--kind=<kind>] <handle>`; its other form, `RETURN [--kind=<kind>] <a node
  /// that makes one>`, is read as that node (`Signatures.returnShape`).
  static let returnHandle = Keyword(
    name: "RETURN", contexts: [.handler],
    forms: [KeywordForm(slots: [.option("kind"), .argument("handle")])],
    milestone: "M2d")

  /// A code instruction's keyword: its slots and where it's used from its signature
  /// (docs/wrappfile/blocks-and-scope.md § "Contexts" - a code instruction's says
  /// `build` and/or `launch`).
  static func code(_ instruction: any WrappaInstruction.Type) -> Keyword {
    let signature = instruction.signature
    var contexts = ContextKind.of(signature.usedIn)
    var form = KeywordForm(
      rest: signature.takesRawCommand ? .raw : .words, slots: signature.slots,
      named: signature.returns != nil)
    switch signature.keyword {
    // docs/wrappfile/syntax.md § "A raw command" - a START's command ends at its AS.
    // docs/wrappfile/instructions.md § "RUN" - an option RUN doesn't have is the runner's.
    case "START", "RUN":
      form.rawEndsAtAS = signature.keyword == "START"
      form.openOptions = true
      form.openOptionsUnchecked =
        "an option RUN or START doesn't have is its command runner's, resolved in M3"
    // docs/wrappfile/instructions.md § "EDIT" - its options are an editor's: wrappa's own
    // are declared on it, and the planner checks the rest against the editors registered.
    case "EDIT":
      form.openOptions = true
    // docs/wrappfile/instructions.md § "MOUNT" - written as a word, or an object after `=`.
    case "MOUNT":
      form.assignment = .optional
      form.argumentOrAssignment = true
    // docs/wrappfile/instructions.md § "TRIGGER" - its options are its signal's fields,
    // and it's what a build's ON body holds.
    case "TRIGGER":
      form.openOptions = true
      contexts.insert(.buildOn)
    // docs/wrappfile/instructions.md § "`ON BUILD END`" - never an APP.
    case "APP": contexts.remove(.buildEnd)
    default: break
    }
    let planned = ["ADD", "RUN", "APP"].contains(signature.keyword)
    return Keyword(
      name: signature.keyword, contexts: contexts, forms: [form],
      milestone: planned ? "M1" : "M3", instruction: instruction)
  }
}
